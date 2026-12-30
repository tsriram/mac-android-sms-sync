package com.smsync

import android.Manifest
import android.app.NotificationManager
import android.bluetooth.BluetoothManager
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.ColorStateList
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.activity.OnBackPressedCallback
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
import androidx.appcompat.app.AlertDialog
import androidx.appcompat.app.AppCompatActivity
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.core.view.isVisible
import androidx.core.widget.doAfterTextChanged
import com.smsync.databinding.ActivityMainBinding
import com.smsync.databinding.RowItemBinding
import com.smsync.databinding.ScreenHomeBinding
import com.smsync.databinding.ScreenScanBinding
import com.smsync.databinding.ScreenSettingsBinding
import com.smsync.databinding.ScreenStepBinding
import com.smsync.databinding.ScreenTypeBinding
import java.util.Locale

/** One screen at a time, chosen from what is actually true, so a restart always lands in the right place. */
class MainActivity : AppCompatActivity() {
    private enum class Screen { WELCOME, SCAN, TYPE, CONNECTING, CODES, NAMES, HOME, SETTINGS }

    /** Where the user chose to be. Everything else follows from permissions and paired Macs. */
    private enum class Place { DEFAULT, SETTINGS, ADD_MAC, CODES }

    private lateinit var root: ActivityMainBinding
    private lateinit var work: ActivityWorkModel
    private val prefs by lazy { getSharedPreferences("smsync_prefs", MODE_PRIVATE) }
    private val ui = Handler(Looper.getMainLooper())

    private var place = Place.DEFAULT
    private var typing = false
    private var typed = ""
    private var connecting = false
    private var connectingSince = 0L
    private var codeExpired = false
    private var cameraAsked = false
    private var cameraFailed = false
    private var codesPending = false
    private var codesFailed = false
    private var permissionPending = false

    private var shown: Screen? = null
    private var render: () -> Unit = {}
    private var scanner: CodeScanner? = null

    private val permission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        permissionPending = false
        val asked = askedPermission ?: return@registerForActivityResult
        askedPermission = null
        prefs.edit().putInt("permission_refused_$asked", if (granted) 0 else refusals(asked) + 1).apply()
        when (asked) {
            Manifest.permission.READ_SMS -> if (granted) startSync()
            Manifest.permission.READ_CONTACTS -> {
                prefs.edit().putBoolean(NAMES_ANSWERED, true).apply()
                if (granted) SmsSyncService.announceChange()
            }
        }
        update()
    }
    private var askedPermission: String? = null
    private val codeDialog = registerForActivityResult(ActivityResultContracts.StartIntentSenderForResult()) {
        // Allowing is reported separately; closing the dialog any other way is not an error.
        if (it.resultCode != RESULT_OK) finishApproval(false)
    }

    private val statusReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) { work.refresh(); update() }
    }
    private val tick = object : Runnable {
        override fun run() {
            work.refresh()
            update()
            ui.postDelayed(this, 1_500)
        }
    }

    companion object {
        private const val NAMES_ANSWERED = "names_answered"
        private const val CODES_ANSWERED = "codes_answered"
        private const val SETUP_DONE = "setup_done"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        root = ActivityMainBinding.inflate(layoutInflater)
        setContentView(root.root)
        ViewCompat.setOnApplyWindowInsetsListener(root.root) { view, insets ->
            val bars = insets.getInsets(WindowInsetsCompat.Type.systemBars() or
                WindowInsetsCompat.Type.displayCutout() or WindowInsetsCompat.Type.ime())
            view.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            WindowInsetsCompat.CONSUMED
        }
        savedInstanceState?.let {
            place = Place.values()[it.getInt("place")]
            typing = it.getBoolean("typing"); typed = it.getString("typed", "")
            connecting = it.getBoolean("connecting"); connectingSince = it.getLong("connectingSince")
            cameraAsked = it.getBoolean("cameraAsked"); codesFailed = it.getBoolean("codesFailed")
            askedPermission = it.getString("askedPermission"); permissionPending = askedPermission != null
        }
        onBackPressedDispatcher.addCallback(this, back)
        work = androidx.lifecycle.ViewModelProvider(this)[ActivityWorkModel::class.java]
        work.pairings.observe(this) { update() }
        work.message.observe(this) { if (it != null) { toast(getString(it)); work.consumeMessage() } }
        ContextCompat.registerReceiver(this, statusReceiver, IntentFilter(SmsSyncService.ACTION_STATUS),
            ContextCompat.RECEIVER_NOT_EXPORTED)
    }

    override fun onStart() {
        super.onStart()
        // Opening the app is enough to resume sync that Android stopped.
        SyncRestart.resume(this)
        cameraFailed = false
        ui.post(tick)
    }

    override fun onStop() {
        ui.removeCallbacks(tick)
        super.onStop()
    }

    override fun onDestroy() {
        ui.removeCallbacksAndMessages(null)
        scanner?.stop()
        unregisterReceiver(statusReceiver)
        super.onDestroy()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putInt("place", place.ordinal)
        outState.putBoolean("typing", typing); outState.putString("typed", typed)
        outState.putBoolean("connecting", connecting); outState.putLong("connectingSince", connectingSince)
        outState.putBoolean("cameraAsked", cameraAsked); outState.putBoolean("codesFailed", codesFailed)
        outState.putString("askedPermission", askedPermission)
        super.onSaveInstanceState(outState)
    }

    // region Choosing the screen

    private val back = object : OnBackPressedCallback(false) {
        override fun handleOnBackPressed() = goBack()
    }

    private fun goBack() {
        when (shown) {
            Screen.CONNECTING -> { PairingOffer.cancel(); connecting = false }
            Screen.TYPE -> typing = false
            Screen.SCAN -> place = Place.SETTINGS
            else -> place = Place.DEFAULT
        }
        update()
    }

    private fun canGoBack(screen: Screen) = when (screen) {
        Screen.CONNECTING, Screen.TYPE, Screen.SETTINGS -> true
        Screen.SCAN -> place == Place.ADD_MAC
        Screen.CODES -> place == Place.CODES
        else -> false
    }

    private fun choose(state: ActivityWorkModel.Pairings): Screen {
        val paired = state.macs.isNotEmpty()
        val done = prefs.getBoolean(SETUP_DONE, false) && paired
        if (!hasAccess(Manifest.permission.READ_SMS) && !done) return Screen.WELCOME
        if (connecting) return Screen.CONNECTING
        if (!paired || place == Place.ADD_MAC) return if (typing) Screen.TYPE else Screen.SCAN
        if (place == Place.CODES && state.codesDelayed) return Screen.CODES
        if (place == Place.SETTINGS) return Screen.SETTINGS
        if (done) return Screen.HOME
        if (state.codesDelayed && !prefs.getBoolean(CODES_ANSWERED, false)) return Screen.CODES
        if (!hasAccess(Manifest.permission.READ_CONTACTS) && !prefs.getBoolean(NAMES_ANSWERED, false)) return Screen.NAMES
        prefs.edit().putBoolean(SETUP_DONE, true).apply()
        return Screen.HOME
    }

    private fun update() {
        val state = work.pairings.value ?: return
        if (connecting) {
            when (PairingOffer.state()) {
                PairingOffer.State.WAITING -> {}
                PairingOffer.State.NONE -> { connecting = false; codeExpired = true }
                // The list is read separately, so wait for it to include the new Mac.
                PairingOffer.State.ADMITTED -> if (state.macs.isNotEmpty()) {
                    connecting = false; typing = false; typed = ""
                    if (place == Place.ADD_MAC) { place = Place.SETTINGS; toast(getString(R.string.mac_added)) }
                }
            }
        }
        val screen = choose(state)
        // Pairing needs this phone to be reachable; there is nothing to pause yet.
        if (screen in setOf(Screen.SCAN, Screen.TYPE, Screen.CONNECTING) && !SmsSyncService.isRunning) startSync()
        back.isEnabled = canGoBack(screen)
        if (screen != shown) {
            scanner?.stop(); scanner = null
            shown = screen
            root.screen.removeAllViews()
            render = when (screen) {
                Screen.WELCOME -> welcome()
                Screen.SCAN -> scan()
                Screen.TYPE -> type()
                Screen.CONNECTING -> connect()
                Screen.CODES -> codes()
                Screen.NAMES -> names()
                Screen.HOME -> home()
                Screen.SETTINGS -> settings()
            }
            val dark = screen == Screen.SCAN
            root.screen.setBackgroundColor(color(if (dark) R.color.scan_bg else R.color.page_bg))
            val light = !dark && resources.getBoolean(R.bool.light_system_bars)
            WindowInsetsControllerCompat(window, root.root).apply {
                isAppearanceLightStatusBars = light; isAppearanceLightNavigationBars = light
            }
            if (Build.VERSION.SDK_INT < 35) @Suppress("DEPRECATION") {
                window.statusBarColor = color(if (dark) R.color.scan_bg else R.color.page_bg)
                if (Build.VERSION.SDK_INT >= 27) window.navigationBarColor = window.statusBarColor
            }
        }
        render()
    }

    // endregion
    // region Setup screens

    private fun step(number: Int, art: Int, @StringRes title: Int, @StringRes text: Int) =
        ScreenStepBinding.inflate(layoutInflater, root.screen, true).apply {
            progress(progress, number, false)
            layoutInflater.inflate(art, this.art, true)
            heading(this.title)
            this.title.setText(title)
            body.setText(text)
        }

    /** Android 17 adds a step, so earlier versions show one fewer. */
    private fun progress(view: LinearLayout, number: Int, dark: Boolean) {
        val total = if (CompanionAccess.canRequest(this)) 4 else 3
        val current = if (total == 3 && number == 4) 3 else number
        view.isVisible = number > 0
        view.removeAllViews()
        repeat(total) { index ->
            view.addView(View(this).apply {
                setBackgroundResource(R.drawable.bg_segment)
                backgroundTintList = ColorStateList.valueOf(color(when {
                    index < current -> if (dark) R.color.scan_accent else R.color.accent
                    dark -> R.color.scan_card
                    else -> R.color.divider
                }))
            }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f).apply {
                if (index > 0) marginStart = dp(6)
            })
        }
        view.contentDescription = getString(R.string.step_of, current, total)
        ViewCompat.setScreenReaderFocusable(view, true)
    }

    private fun welcome(): () -> Unit {
        val view = step(1, R.layout.art_devices, R.string.welcome_title, R.string.welcome_body)
        row(view.rows, R.drawable.ic_lock, R.string.welcome_private, getString(R.string.welcome_private_detail))
        row(view.rows, R.drawable.ic_eye, R.string.welcome_reads, getString(R.string.welcome_reads_detail))
        row(view.rows, R.drawable.ic_chat, R.string.welcome_no_sending, getString(R.string.welcome_no_sending_detail))
        view.secondary.isVisible = false
        view.footnote.isVisible = true
        view.footnote.setText(R.string.welcome_scope)
        view.primary.setOnClickListener { request(Manifest.permission.READ_SMS) }
        return {
            val blocked = needsSettings(Manifest.permission.READ_SMS)
            view.primary.setText(if (blocked) R.string.open_settings else R.string.welcome_allow)
            problem(view.problem, when {
                blocked -> R.string.welcome_blocked
                refusals(Manifest.permission.READ_SMS) > 0 -> R.string.welcome_denied
                else -> null
            })
        }
    }

    private fun scan(): () -> Unit {
        val view = ScreenScanBinding.inflate(layoutInflater, root.screen, true)
        progress(view.progress, if (place == Place.ADD_MAC) 0 else 2, true)
        heading(view.title)
        view.typeCode.setOnClickListener { typing = true; update() }
        view.cameraAllow.setOnClickListener { cameraFailed = false; request(Manifest.permission.CAMERA) }
        view.network.setOnClickListener { if (offline()) open(Intent(Settings.ACTION_WIFI_SETTINGS)) }
        val hasCamera = packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)
        return {
            val allowed = hasAccess(Manifest.permission.CAMERA)
            if (hasCamera && !allowed && !cameraAsked && !permissionPending) {
                cameraAsked = true
                request(Manifest.permission.CAMERA)
            }
            val usable = hasCamera && allowed && !cameraFailed
            if (usable && scanner == null) {
                scanner = CodeScanner(this, onCode = ::connectTo, onFailure = { cameraFailed = true; scanner = null; update() })
                    .also { it.start(this, view.preview) }
            }
            view.cameraOff.isVisible = !usable && !permissionPending
            view.cameraAllow.isVisible = hasCamera
            view.cameraAllow.setText(when {
                allowed -> R.string.try_again
                needsSettings(Manifest.permission.CAMERA) -> R.string.open_settings
                else -> R.string.scan_allow_camera
            })
            view.cameraMessage.setText(if (allowed || !hasCamera) R.string.scan_camera_failed else R.string.scan_camera_needed)
            view.problem.isVisible = codeExpired
            view.problem.setText(R.string.connect_expired)
            view.networkIcon.setImageResource(if (offline()) R.drawable.ic_wifi_off else R.drawable.ic_wifi)
            view.networkText.setText(if (offline()) R.string.scan_no_wifi else R.string.scan_wifi)
            view.network.isClickable = offline()
        }
    }

    private fun type(): () -> Unit {
        val view = ScreenTypeBinding.inflate(layoutInflater, root.screen, true)
        heading(view.title)
        view.back.setOnClickListener { goBack() }
        fun check() {
            val missing = PairingOffer.charactersMissing(typed)
            view.connect.isEnabled = missing == 0
            view.codeLayout.helperText = if (missing == 0) getString(R.string.type_ready)
                else resources.getQuantityString(R.plurals.type_missing, missing, missing)
        }
        fun submit() { if (PairingOffer.charactersMissing(typed) == 0) connectTo(PairingOffer.normalize(typed)) }
        view.code.setText(typed)
        view.code.doAfterTextChanged { typed = it?.toString().orEmpty(); check() }
        view.code.setOnEditorActionListener { _, _, _ -> submit(); true }
        view.connect.setOnClickListener { submit() }
        check()
        view.code.requestFocus()
        WindowInsetsControllerCompat(window, view.code).show(WindowInsetsCompat.Type.ime())
        return {}
    }

    private fun connectTo(code: String) {
        PairingOffer.expect(code)
        connecting = true
        connectingSince = SystemClock.elapsedRealtime()
        codeExpired = false
        update()
    }

    private fun connect(): () -> Unit {
        val view = step(if (place == Place.ADD_MAC) 0 else 2, R.layout.art_connecting, R.string.connect_title, R.string.connect_body)
        view.art.background = null
        view.primary.isVisible = false
        view.secondary.setText(R.string.cancel)
        view.secondary.setOnClickListener { goBack() }
        view.primary.setText(R.string.open_wifi)
        view.primary.setOnClickListener { open(Intent(Settings.ACTION_WIFI_SETTINGS)) }
        return {
            val slow = SystemClock.elapsedRealtime() - connectingSince > 12_000
            view.primary.isVisible = offline()
            val text = when {
                offline() -> getString(R.string.connect_no_wifi)
                !slow -> null
                else -> SmsSyncService.address?.let { getString(R.string.connect_slow, it) }
            }
            view.problem.isVisible = text != null
            if (view.problem.text.toString() != text.orEmpty()) view.problem.text = text
        }
    }

    private fun codes(): () -> Unit {
        val setup = place != Place.CODES
        val opened = SystemClock.elapsedRealtime()
        val view = step(if (setup) 3 else 0, R.layout.art_codes, R.string.codes_title, R.string.codes_body)
        row(view.rows, R.drawable.ic_laptop, R.string.codes_close, getString(R.string.codes_close_detail))
        view.note.isVisible = setup
        view.noteText.text = getString(R.string.connected_to, macName())
        view.secondary.setText(if (setup) R.string.skip else R.string.cancel)
        view.secondary.setOnClickListener {
            if (setup) { prefs.edit().putBoolean(CODES_ANSWERED, true).apply(); update() } else goBack()
        }
        view.primary.setOnClickListener { if (bluetoothOn()) approve() else open(Intent(Settings.ACTION_BLUETOOTH_SETTINGS)) }
        return {
            view.primary.isEnabled = !codesPending
            view.primary.text = when {
                codesPending -> getString(R.string.codes_looking)
                !bluetoothOn() -> getString(R.string.codes_bluetooth)
                else -> getString(R.string.codes_approve, macName())
            }
            problem(view.problem, when {
                // A Mac that just paired needs a moment to connect.
                !SmsSyncService.isClientConnected && SystemClock.elapsedRealtime() - opened > 8_000 -> R.string.codes_mac_away
                codesFailed && !codesPending -> R.string.codes_failed
                else -> null
            })
        }
    }

    private fun names(): () -> Unit {
        val view = step(4, R.layout.art_names, R.string.names_title, R.string.names_body)
        view.primary.setText(R.string.names_allow)
        view.primary.setOnClickListener { request(Manifest.permission.READ_CONTACTS) }
        view.secondary.setText(R.string.not_now)
        view.secondary.setOnClickListener { prefs.edit().putBoolean(NAMES_ANSWERED, true).apply(); update() }
        return {}
    }

    // endregion
    // region Every day

    private class Status(@DrawableRes val icon: Int, val title: String, val body: String,
        @StringRes val fix: Int? = null, val canPause: Boolean = false, val problem: Boolean = true, val action: () -> Unit = {})

    private fun status(): Status {
        val mac = macName()
        val seen = lastSeen()
        return when {
            !hasAccess(Manifest.permission.READ_SMS) -> Status(R.drawable.ic_alert, getString(R.string.home_no_access),
                getString(R.string.home_no_access_detail), if (needsSettings(Manifest.permission.READ_SMS)) R.string.open_settings
                    else R.string.welcome_allow) { request(Manifest.permission.READ_SMS) }
            !SmsSyncService.isRunning && SyncRestart.isWanted(this) -> Status(R.drawable.ic_alert, getString(R.string.home_stopped),
                getString(R.string.home_stopped_detail), R.string.resume) { startSync() }
            !SmsSyncService.isRunning -> Status(R.drawable.ic_pause, getString(R.string.home_paused),
                getString(R.string.home_paused_detail), R.string.resume, problem = false) { startSync() }
            offline() -> Status(R.drawable.ic_wifi_off, getString(R.string.home_no_wifi),
                getString(R.string.home_no_wifi_detail), R.string.open_wifi, canPause = true) { open(Intent(Settings.ACTION_WIFI_SETTINGS)) }
            SmsSyncService.state == SmsSyncService.State.STARTING -> Status(R.drawable.ic_wifi, getString(R.string.home_starting),
                getString(R.string.home_starting_detail), canPause = true, problem = false)
            SmsSyncService.state == SmsSyncService.State.RETRYING -> Status(R.drawable.ic_alert, getString(R.string.home_retrying),
                getString(R.string.home_retrying_detail), canPause = true)
            SmsSyncService.isCopying -> Status(R.drawable.ic_chat, getString(R.string.home_copying),
                getString(R.string.home_copying_detail), canPause = true, problem = false)
            SmsSyncService.isClientConnected -> Status(R.drawable.ic_check, getString(R.string.home_connected),
                if (seen == null) getString(R.string.home_connected_detail, mac) else getString(R.string.home_connected_seen, mac, seen),
                canPause = true, problem = false)
            else -> Status(R.drawable.ic_laptop, getString(R.string.home_waiting),
                if (seen == null) getString(R.string.home_waiting_detail) else getString(R.string.home_waiting_seen, mac, seen),
                canPause = true, problem = false)
        }
    }

    private fun home(): () -> Unit {
        val view = ScreenHomeBinding.inflate(layoutInflater, root.screen, true)
        heading(view.title)
        view.settings.setOnClickListener { place = Place.SETTINGS; update() }
        view.pause.setOnClickListener {
            SyncRestart.setWanted(this, false)
            stopService(Intent(this, SmsSyncService::class.java))
        }
        val codes = codesRow(view.rows)
        val names = namesRow(view.rows)
        val macs = row(view.rows, R.drawable.ic_laptop, R.string.settings_macs) { place = Place.SETTINGS; update() }
        return {
            val now = status()
            view.icon.setImageResource(now.icon)
            view.icon.imageTintList = ColorStateList.valueOf(color(if (now.problem) R.color.attention else R.color.accent))
            view.icon.backgroundTintList = ColorStateList.valueOf(color(if (now.problem) R.color.attention_wash else R.color.accent_wash))
            say(view.title, now.title)
            say(view.body, now.body)
            view.fix.isVisible = now.fix != null
            now.fix?.let { view.fix.setText(it) }
            view.fix.setOnClickListener { now.action() }
            view.pause.isVisible = now.canPause
            view.footnote.isVisible = SmsSyncService.isRunning
            codes(); names()
            detail(macs, work.pairings.value?.macs.orEmpty().joinToString { it.name ?: getString(R.string.unnamed_mac) })
        }
    }

    private fun codesRow(parent: LinearLayout): () -> Unit {
        val row = row(parent, R.drawable.ic_key, R.string.codes_row) { if (codesDelayed()) { codesFailed = false; place = Place.CODES; update() } }
        return {
            detail(row, getString(if (codesDelayed()) R.string.codes_late else R.string.codes_on_time))
            value(row, if (codesDelayed()) R.string.fix else R.string.on, codesDelayed())
        }
    }

    private fun namesRow(parent: LinearLayout): () -> Unit {
        val row = row(parent, R.drawable.ic_person, R.string.names_row) { request(Manifest.permission.READ_CONTACTS) }
        return {
            val on = hasAccess(Manifest.permission.READ_CONTACTS)
            detail(row, if (on) null else getString(R.string.names_off))
            value(row, if (on) R.string.on else R.string.turn_on, true)
        }
    }

    private fun settings(): () -> Unit {
        val view = ScreenSettingsBinding.inflate(layoutInflater, root.screen, true)
        heading(view.title); heading(view.macsHeading); heading(view.messagesHeading); heading(view.notificationsHeading)
        view.back.setOnClickListener { goBack() }
        val codes = codesRow(view.messages)
        val names = namesRow(view.messages)
        val country = row(view.messages, R.drawable.ic_globe, R.string.country_row) { chooseCountry() }
        val alerts = row(view.notifications, R.drawable.ic_bell, R.string.alerts_row) { request(Manifest.permission.POST_NOTIFICATIONS) }
        var listed: List<AuthManager.PairedMac>? = null
        var connected: Boolean? = null
        return {
            codes(); names()
            detail(country, prefs.getString("contact_number_region", null)?.let(::countryName) ?: getString(R.string.country_automatic))
            value(alerts, if (notificationsOn()) R.string.on else R.string.turn_on, true)
            val macs = work.pairings.value?.macs.orEmpty()
            if (macs != listed || connected != SmsSyncService.isClientConnected) {
                listed = macs
                connected = SmsSyncService.isClientConnected
                view.macs.removeAllViews()
                for (mac in macs) {
                    val name = mac.name ?: getString(R.string.unnamed_mac)
                    val row = row(view.macs, R.drawable.ic_laptop, name, when {
                        macs.size == 1 && connected == true -> getString(R.string.mac_connected)
                        mac.seenAt != null -> getString(R.string.mac_seen, ago(mac.seenAt))
                        else -> null
                    })
                    row.action.isVisible = true
                    row.action.setText(R.string.remove)
                    row.action.contentDescription = getString(R.string.remove_named, name)
                    row.action.setOnClickListener { confirmRemoval(mac, name) }
                }
                row(view.macs, R.drawable.ic_scan, R.string.add_mac) { codeExpired = false; place = Place.ADD_MAC; update() }
            }
        }
    }

    private fun confirmRemoval(mac: AuthManager.PairedMac, name: String) {
        AlertDialog.Builder(this).setTitle(getString(R.string.remove_title, name)).setMessage(R.string.remove_detail)
            .setNegativeButton(R.string.cancel, null)
            .setPositiveButton(R.string.remove) { _, _ -> work.revokeMac(mac.id) }.show()
    }

    private fun chooseCountry() {
        val countries = Locale.getISOCountries().sortedBy(::countryName)
        val choices = listOf(getString(R.string.country_automatic)) + countries.map(::countryName)
        val current = prefs.getString("contact_number_region", null)
        AlertDialog.Builder(this).setTitle(R.string.country_title)
            .setSingleChoiceItems(choices.toTypedArray(), if (current == null) 0 else countries.indexOf(current) + 1) { dialog, index ->
                val chosen = if (index == 0) null else countries[index - 1]
                dialog.dismiss()
                if (chosen != current) {
                    prefs.edit().putString("contact_number_region", chosen).apply()
                    // The country is fixed while sync runs, so restart it.
                    if (SmsSyncService.isRunning) {
                        stopService(Intent(this, SmsSyncService::class.java))
                        ui.postDelayed({ if (!SmsSyncService.isRunning) startSync() }, 500)
                    }
                }
                update()
            }
            .setNegativeButton(R.string.cancel, null).show()
    }

    // endregion
    // region Actions

    private fun startSync() {
        if (!hasAccess(Manifest.permission.READ_SMS)) return
        SyncRestart.setWanted(this, true)
        SyncRestart.resume(this)
    }

    private fun approve() {
        if (codesPending || Build.VERSION.SDK_INT < 37 || !CompanionAccess.canRequest(this)) return
        codesPending = true
        codesFailed = false
        SmsSyncService.approvingCodes(true) // The connected Mac now makes itself findable.
        update()
        CompanionAccess.request(this, onDialog = { sender ->
            if (isDestroyed) return@request
            try { codeDialog.launch(IntentSenderRequest.Builder(sender).build()) }
            catch (_: RuntimeException) { finishApproval(false) }
        }, onDone = { allowed -> if (!isDestroyed) finishApproval(allowed) })
    }

    private fun finishApproval(allowed: Boolean) {
        codesPending = false
        codesFailed = !allowed
        SmsSyncService.approvingCodes(false)
        if (allowed) {
            prefs.edit().putBoolean(CODES_ANSWERED, true).apply()
            if (place == Place.CODES) place = Place.DEFAULT
            toast(getString(R.string.codes_done))
        }
        work.refresh()
        update()
    }

    private fun request(permission: String) {
        if (permissionPending) return
        if (hasAccess(permission) || needsSettings(permission) ||
            permission == Manifest.permission.POST_NOTIFICATIONS && Build.VERSION.SDK_INT < 33) {
            openPermissionSettings(permission)
            return
        }
        permissionPending = true
        askedPermission = permission
        try { this.permission.launch(permission) }
        catch (_: RuntimeException) { permissionPending = false; askedPermission = null; openPermissionSettings(permission) }
    }

    private fun openPermissionSettings(permission: String) {
        if (permission != Manifest.permission.POST_NOTIFICATIONS) {
            open(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
        } else open(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
    }

    private fun open(intent: Intent) {
        try { startActivity(intent) } catch (_: ActivityNotFoundException) { toast(getString(R.string.settings_unavailable)) }
    }

    // endregion
    // region Facts

    private fun hasAccess(permission: String) =
        ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED

    private fun refusals(permission: String) = prefs.getInt("permission_refused_$permission", 0)

    /** Android stops showing its prompt after repeated refusals. One could just be a dismissed prompt. */
    private fun needsSettings(permission: String) = !hasAccess(permission) && refusals(permission) >= 2 &&
        !ActivityCompat.shouldShowRequestPermissionRationale(this, permission)

    private fun notificationsOn() = NotificationManagerCompat.from(this).areNotificationsEnabled() &&
        getSystemService(NotificationManager::class.java).getNotificationChannel(SyncRestart.CHANNEL_ID)?.importance !=
        NotificationManager.IMPORTANCE_NONE

    private fun offline() = SmsSyncService.isRunning && SmsSyncService.state == SmsSyncService.State.NO_WIFI
    private fun codesDelayed() = work.pairings.value?.codesDelayed == true
    private fun bluetoothOn() = runCatching { getSystemService(BluetoothManager::class.java).adapter.isEnabled }.getOrDefault(true)
    private fun macName() = work.pairings.value?.macs?.firstOrNull()?.name ?: getString(R.string.your_mac)
    private fun lastSeen() = prefs.getLong("last_data_request_at", 0).takeIf { it > 0 }?.let(::ago)
    private fun countryName(code: String) = Locale.Builder().setRegion(code).build().displayCountry
    private fun ago(at: Long) = if (System.currentTimeMillis() - at < 60_000) getString(R.string.just_now)
        else android.text.format.DateUtils.getRelativeTimeSpanString(at, System.currentTimeMillis(),
            android.text.format.DateUtils.MINUTE_IN_MILLIS).toString()

    // endregion
    // region Views

    private fun row(parent: LinearLayout, @DrawableRes icon: Int, @StringRes title: Int, detail: String? = null, click: (() -> Unit)? = null) =
        row(parent, icon, getString(title), detail, click)

    private fun row(parent: LinearLayout, @DrawableRes icon: Int, title: String, detail: String? = null, click: (() -> Unit)? = null) =
        RowItemBinding.inflate(LayoutInflater.from(this), parent, true).also { row ->
            row.icon.setImageResource(icon)
            row.title.text = title
            detail(row, detail)
            row.value.isVisible = false
            row.chevron.isVisible = click != null
            if (click != null) {
                val attribute = android.util.TypedValue()
                theme.resolveAttribute(android.R.attr.selectableItemBackground, attribute, true)
                row.root.setBackgroundResource(attribute.resourceId)
                row.root.setOnClickListener { click() }
            } else ViewCompat.setScreenReaderFocusable(row.root, true)
        }

    private fun detail(row: RowItemBinding, text: String?) { row.detail.isVisible = text != null; row.detail.text = text }

    private fun value(row: RowItemBinding, @StringRes text: Int, opens: Boolean) {
        row.value.isVisible = true
        row.value.setText(text)
        row.chevron.isVisible = opens
        row.root.isClickable = opens
    }

    /** Live regions speak only when the text really changes. */
    private fun say(view: TextView, text: String) { if (view.text.toString() != text) view.text = text }

    private fun problem(view: TextView, @StringRes text: Int?) {
        view.isVisible = text != null
        if (text != null) say(view, getString(text))
    }

    private fun heading(view: View) = ViewCompat.setAccessibilityHeading(view, true)
    private fun color(id: Int) = ContextCompat.getColor(this, id)
    private fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()
    private fun toast(text: String) = Toast.makeText(this, text, Toast.LENGTH_LONG).show()

    // endregion
}
