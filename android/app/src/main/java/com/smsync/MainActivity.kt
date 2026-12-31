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
import android.text.Editable
import android.text.TextWatcher
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.BaseAdapter
import android.widget.LinearLayout
import android.widget.Switch
import android.widget.TextView
import android.widget.Toast
import androidx.activity.OnBackPressedCallback
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
import androidx.appcompat.app.AppCompatActivity
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.graphics.Insets
import androidx.core.view.AccessibilityDelegateCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.core.view.accessibility.AccessibilityNodeInfoCompat
import androidx.core.view.isVisible
import androidx.core.widget.doAfterTextChanged
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.smsync.databinding.ActivityMainBinding
import com.smsync.databinding.ConnectHelpBinding
import com.smsync.databinding.HeadingItemBinding
import com.smsync.databinding.RowItemBinding
import com.smsync.databinding.ScreenCameraBinding
import com.smsync.databinding.ScreenCountryBinding
import com.smsync.databinding.ScreenHomeBinding
import com.smsync.databinding.ScreenStepBinding
import com.smsync.databinding.ScreenTypeBinding
import java.util.Locale

/** One screen at a time, chosen from what is actually true, so a restart always lands in the right place. */
class MainActivity : AppCompatActivity() {
    private enum class Screen { WELCOME, SCAN, CAMERA, TYPE, CONNECTING, CODES, EXTRAS, HOME, COUNTRY }

    /** Where the user chose to be. Everything else follows from permissions and paired Macs. */
    private enum class Place { DEFAULT, ADD_MAC, CODES, COUNTRY }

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
    private var cameraFailed = false
    private var codesPending = false
    private var codesFailed = false
    private var permissionPending = false
    private var wantsNames = true
    private var wantsAlerts = true
    private var finishing = false
    private var justSetUp = false

    private var shown: Screen? = null
    private var render: () -> Unit = {}
    private var scanner: CodeScanner? = null
    private var bars = Insets.NONE
    private var pageHeading: TextView? = null

    private val permissions = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { results ->
        permissionPending = false // An empty result means Android dropped the question, not a refusal.
        prefs.edit().apply {
            for ((name, granted) in results) putInt("permission_refused_$name", if (granted) 0 else refusals(name) + 1)
            if (finishing && results.isNotEmpty()) putBoolean(EXTRAS_ANSWERED, true)
        }.apply()
        finishing = false
        if (results[Manifest.permission.READ_SMS] == true) startSync()
        if (results[Manifest.permission.READ_CONTACTS] == true) SmsSyncService.announceChange()
        update()
    }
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
        private const val EXTRAS_ANSWERED = "extras_answered"
        private const val CODES_ANSWERED = "codes_answered"
        private const val SETUP_DONE = "setup_done"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        root = ActivityMainBinding.inflate(layoutInflater)
        setContentView(root.root)
        ViewCompat.setOnApplyWindowInsetsListener(root.root) { _, insets ->
            bars = insets.getInsets(WindowInsetsCompat.Type.systemBars() or
                WindowInsetsCompat.Type.displayCutout() or WindowInsetsCompat.Type.ime())
            applyInsets()
            WindowInsetsCompat.CONSUMED
        }
        savedInstanceState?.let {
            place = Place.values()[it.getInt("place")]
            typing = it.getBoolean("typing"); typed = it.getString("typed", "")
            connecting = it.getBoolean("connecting"); connectingSince = it.getLong("connectingSince")
            codesFailed = it.getBoolean("codesFailed"); justSetUp = it.getBoolean("justSetUp")
            permissionPending = it.getBoolean("permissionPending"); finishing = it.getBoolean("finishing")
            wantsNames = it.getBoolean("wantsNames"); wantsAlerts = it.getBoolean("wantsAlerts")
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
        outState.putBoolean("codesFailed", codesFailed); outState.putBoolean("justSetUp", justSetUp)
        outState.putBoolean("permissionPending", permissionPending); outState.putBoolean("finishing", finishing)
        outState.putBoolean("wantsNames", wantsNames); outState.putBoolean("wantsAlerts", wantsAlerts)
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
            else -> place = Place.DEFAULT
        }
        update()
    }

    private fun canGoBack(screen: Screen) = when (screen) {
        Screen.CONNECTING, Screen.TYPE, Screen.COUNTRY -> true
        Screen.SCAN, Screen.CAMERA -> place == Place.ADD_MAC
        Screen.CODES -> place == Place.CODES
        else -> false
    }

    private fun choose(state: ActivityWorkModel.Pairings): Screen {
        val paired = state.macs.isNotEmpty()
        val done = prefs.getBoolean(SETUP_DONE, false) && paired
        if (!hasAccess(Manifest.permission.READ_SMS) && !done) return Screen.WELCOME
        if (connecting) return Screen.CONNECTING
        if (!paired || place == Place.ADD_MAC) return when {
            typing -> Screen.TYPE
            cameraReady() -> Screen.CAMERA
            else -> Screen.SCAN
        }
        if (place == Place.CODES && state.codesDelayed) return Screen.CODES
        if (place == Place.COUNTRY && paired) return Screen.COUNTRY
        if (done) return Screen.HOME
        if (state.codesDelayed && !prefs.getBoolean(CODES_ANSWERED, false)) return Screen.CODES
        if (!prefs.getBoolean(EXTRAS_ANSWERED, false)) return Screen.EXTRAS
        justSetUp = true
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
                    if (place == Place.ADD_MAC) { place = Place.DEFAULT; toast(getString(R.string.mac_added)) }
                }
            }
        }
        val screen = choose(state)
        // Pairing needs this phone to be reachable; there is nothing to pause yet.
        if (screen in setOf(Screen.SCAN, Screen.CAMERA, Screen.TYPE, Screen.CONNECTING) && !SmsSyncService.isRunning) startSync()
        back.isEnabled = canGoBack(screen)
        if (screen != shown) {
            scanner?.stop(); scanner = null
            val first = shown == null
            shown = screen
            pageHeading = null
            root.screen.removeAllViews()
            render = when (screen) {
                Screen.WELCOME -> welcome()
                Screen.SCAN -> scan()
                Screen.CAMERA -> camera()
                Screen.TYPE -> type()
                Screen.CONNECTING -> connect()
                Screen.CODES -> codes()
                Screen.EXTRAS -> extras()
                Screen.HOME -> home()
                Screen.COUNTRY -> country()
            }
            val dark = screen == Screen.CAMERA
            root.screen.setBackgroundColor(color(if (dark) R.color.scan_bg else R.color.page_bg))
            val light = !dark && resources.getBoolean(R.bool.light_system_bars)
            WindowInsetsControllerCompat(window, root.root).apply {
                isAppearanceLightStatusBars = light; isAppearanceLightNavigationBars = light
            }
            if (Build.VERSION.SDK_INT < 35) @Suppress("DEPRECATION") {
                window.statusBarColor = color(if (dark) R.color.scan_bg else R.color.page_bg)
                if (Build.VERSION.SDK_INT >= 27) window.navigationBarColor = window.statusBarColor
            }
            applyInsets()
            val page = root.screen.getChildAt(0)
            ViewCompat.setAccessibilityPaneTitle(page, pageHeading?.text) // Says where you are now.
            if (!first) { page.alpha = 0f; page.animate().alpha(1f).setDuration(150) }
        }
        render()
    }

    /** Pages stay clear of the system bars and readably narrow; only the camera fills the window. */
    private fun applyInsets() {
        val camera = shown == Screen.CAMERA
        val wide = (dp(resources.configuration.screenWidthDp) - bars.left - bars.right - dp(600)) / 2
        val side = if (camera) 0 else maxOf(0, wide)
        if (camera) root.root.setPadding(0, 0, 0, 0)
        else root.root.setPadding(bars.left + side, bars.top, bars.right + side, bars.bottom)
        if (camera) {
            root.root.findViewById<View>(R.id.top)?.setPadding(bars.left, bars.top, bars.right, 0)
            root.root.findViewById<View>(R.id.bottom)?.setPadding(bars.left, 0, bars.right, bars.bottom)
        }
    }

    // endregion
    // region Setup screens

    private fun step(number: Int, @DrawableRes art: Int, @StringRes title: Int, @StringRes text: Int) =
        ScreenStepBinding.inflate(layoutInflater, root.screen, true).apply {
            progress(progress, number, false)
            icon.setImageResource(art)
            icon.imageTintList = ColorStateList.valueOf(color(R.color.accent))
            this.title.setText(title)
            page(this.title)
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
                    index < current -> if (dark) R.color.scan_text else R.color.accent
                    dark -> R.color.scan_line
                    else -> R.color.fill
                }))
            }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f).apply {
                if (index > 0) marginStart = dp(6)
            })
        }
        view.contentDescription = getString(R.string.step_of, current, total)
        ViewCompat.setScreenReaderFocusable(view, true)
    }

    private fun welcome(): () -> Unit {
        val view = step(1, R.drawable.ic_launcher_foreground, R.string.welcome_title, R.string.welcome_body)
        view.icon.imageTintList = null
        view.icon.backgroundTintList = ColorStateList.valueOf(color(R.color.ic_launcher_background))
        view.icon.setPadding(0, 0, 0, 0)
        view.icon.scaleType = android.widget.ImageView.ScaleType.CENTER // Launchers crop the picture the same way.
        row(view.rows, R.drawable.ic_lock, R.string.welcome_private, getString(R.string.welcome_private_detail))
        row(view.rows, R.drawable.ic_chat, R.string.welcome_no_sending, getString(R.string.welcome_no_sending_detail))
        view.secondary.isVisible = false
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

    /** Says why before Android asks. Once the camera is allowed, [camera] takes its place. */
    private fun scan(): () -> Unit {
        val view = step(if (place == Place.ADD_MAC) 0 else 2, R.drawable.ic_scan, R.string.scan_title, R.string.scan_body)
        val type = { typing = true; update() }
        view.problem.setOnClickListener { if (offline()) open(Intent(Settings.ACTION_WIFI_SETTINGS)) }
        view.secondary.setText(R.string.scan_type_instead)
        view.secondary.setOnClickListener { type() }
        view.primary.setOnClickListener {
            when {
                !hasCamera() -> type()
                cameraFailed -> { cameraFailed = false; update() }
                else -> request(Manifest.permission.CAMERA)
            }
        }
        return {
            val blocked = needsSettings(Manifest.permission.CAMERA)
            view.secondary.isVisible = hasCamera()
            view.primary.setText(when {
                !hasCamera() -> R.string.type_title
                cameraFailed -> R.string.try_again
                blocked -> R.string.open_settings
                else -> R.string.scan_start
            })
            problem(view.problem, when {
                offline() -> R.string.scan_no_wifi
                codeExpired -> R.string.connect_expired
                !hasCamera() -> R.string.scan_no_camera
                cameraFailed -> R.string.scan_camera_failed
                blocked -> R.string.scan_blocked
                refusals(Manifest.permission.CAMERA) > 0 && !hasAccess(Manifest.permission.CAMERA) -> R.string.scan_refused
                else -> null
            })
        }
    }

    private fun camera(): () -> Unit {
        val view = ScreenCameraBinding.inflate(layoutInflater, root.screen, true)
        progress(view.progress, if (place == Place.ADD_MAC) 0 else 2, true)
        page(view.title)
        view.frame.isVisible = resources.configuration.screenHeightDp >= 480
        view.typeCode.setOnClickListener { typing = true; update() }
        view.wifi.setOnClickListener { open(Intent(Settings.ACTION_WIFI_SETTINGS)) }
        scanner = CodeScanner(this, onCode = ::connectTo, onFailure = { cameraFailed = true; scanner = null; update() })
            .also { it.start(this, view.preview) }
        return {
            view.wifi.isVisible = offline()
            say(view.body, getString(if (codeExpired) R.string.connect_expired else R.string.camera_body))
        }
    }

    private fun type(): () -> Unit {
        val view = ScreenTypeBinding.inflate(layoutInflater, root.screen, true)
        page(view.title)
        view.back.setOnClickListener { goBack() }
        fun check() {
            val missing = PairingOffer.charactersMissing(typed)
            view.connect.isVisible = missing == 0
            view.codeLayout.helperText = if (missing == 0) getString(R.string.type_ready)
                else resources.getQuantityString(R.plurals.type_missing, missing, missing)
        }
        fun submit() { if (PairingOffer.charactersMissing(typed) == 0) connectTo(typed) }
        view.code.setText(PairingOffer.grouped(typed))
        view.code.setSelection(view.code.length())
        view.code.addTextChangedListener(object : TextWatcher {
            private var grouping = false
            override fun beforeTextChanged(text: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(text: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(text: Editable) {
                if (grouping) return
                val cursor = PairingOffer.normalize(text.substring(0, view.code.selectionEnd.coerceAtLeast(0))).length
                val was = typed
                typed = PairingOffer.normalize(text.toString())
                val shown = PairingOffer.grouped(typed)
                if (shown != text.toString()) {
                    grouping = true
                    text.replace(0, text.length, shown)
                    view.code.setSelection(PairingOffer.grouped(typed.take(cursor)).length)
                    grouping = false
                }
                check()
                if (typed != was) submit()
            }
        })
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
        val view = step(if (place == Place.ADD_MAC) 0 else 2, R.drawable.ic_laptop, R.string.connect_title, R.string.connect_body)
        val help = ConnectHelpBinding.inflate(layoutInflater, view.rows, true)
        view.icon.isVisible = false
        view.spinner.isVisible = true
        view.secondary.setText(R.string.cancel)
        view.secondary.setOnClickListener { goBack() }
        view.primary.setOnClickListener { if (offline()) open(Intent(Settings.ACTION_WIFI_SETTINGS)) else goBack() }
        return {
            val slow = !offline() && SystemClock.elapsedRealtime() - connectingSince > 12_000
            say(view.title, getString(if (slow) R.string.connect_slow_title else R.string.connect_title))
            say(view.body, getString(if (slow) R.string.connect_slow_body else R.string.connect_body))
            view.rows.isVisible = slow
            help.manual.isVisible = SmsSyncService.address != null
            say(help.address, SmsSyncService.address.orEmpty())
            view.primary.isVisible = slow || offline()
            view.primary.setText(if (offline()) R.string.open_wifi else if (typing) R.string.type_again else R.string.scan_again)
            view.secondary.isVisible = !slow // Starting over already leaves this screen.
            problem(view.problem, if (offline()) R.string.connect_no_wifi else null)
        }
    }

    private fun codes(): () -> Unit {
        val setup = place != Place.CODES
        val opened = SystemClock.elapsedRealtime()
        val view = step(if (setup) 3 else 0, if (setup) R.drawable.ic_check else R.drawable.ic_key,
            if (setup) R.string.codes_title_setup else R.string.codes_title, R.string.codes_body)
        row(view.rows, R.drawable.ic_laptop, R.string.codes_close, getString(R.string.codes_close_detail))
        view.secondary.setText(R.string.not_now)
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

    private fun extras(): () -> Unit {
        val view = step(4, R.drawable.ic_check, R.string.extras_title, R.string.extras_body)
        view.rows.setBackgroundResource(R.drawable.bg_card)
        view.rows.clipToOutline = true
        val names = row(view.rows, R.drawable.ic_person, R.string.names_row, getString(R.string.names_setup)) { wantsNames = !wantsNames; render() }
        val alerts = row(view.rows, R.drawable.ic_bell, R.string.alerts_row, getString(R.string.alerts_setup)) { wantsAlerts = !wantsAlerts; render() }
        view.secondary.isVisible = false
        view.primary.setText(R.string.extras_done)
        view.primary.setOnClickListener {
            prefs.edit().putBoolean(SmsSyncService.NAMES_OFF, !wantsNames).putBoolean(SyncRestart.ALERTS_OFF, !wantsAlerts).apply()
            SmsSyncService.announceChange()
            val missing = mutableListOf<String>()
            if (wantsNames) missing += Manifest.permission.READ_CONTACTS
            if (wantsAlerts && Build.VERSION.SDK_INT >= 33) missing += Manifest.permission.POST_NOTIFICATIONS
            missing.removeAll { hasAccess(it) || needsSettings(it) }
            if (missing.isEmpty()) prefs.edit().putBoolean(EXTRAS_ANSWERED, true).apply()
            else if (!permissionPending) { finishing = true; ask(missing) }
            update()
        }
        return { toggle(names, wantsNames); toggle(alerts, wantsAlerts) }
    }

    // endregion
    // region Every day

    private enum class Pause { NONE, PAUSE, RESUME }

    private class Status(@DrawableRes val icon: Int, val title: String, val body: String, @StringRes val fix: Int? = null,
        val pause: Pause = Pause.PAUSE, val problem: Boolean = false, val copy: LocalServer.CopyProgress? = null, val action: () -> Unit = {})

    private fun status(): Status {
        val macs = work.pairings.value?.macs.orEmpty()
        val connected = macs.count { it.id in SmsSyncService.connectedMacs }
        val seen = lastSeen()
        val copy = SmsSyncService.copying
        // A pause or a lost connection keeps the bar where it stopped.
        val left = SmsSyncService.unfinished(this)?.takeIf { it.total > 0 }
        val soFar = left?.let { getString(if (it.first) R.string.home_copied_so_far else R.string.home_checked_so_far, number(it.done), number(it.total)) }
        val connectedTo = if (macs.size > 1) getString(R.string.home_connected_some, connected, macs.size) else getString(R.string.home_connected, macName())
        return when {
            !hasAccess(Manifest.permission.READ_SMS) -> Status(R.drawable.ic_alert, getString(R.string.home_no_access),
                getString(R.string.home_no_access_detail), if (needsSettings(Manifest.permission.READ_SMS)) R.string.open_settings
                    else R.string.welcome_allow, Pause.NONE, true) { request(Manifest.permission.READ_SMS) }
            !SmsSyncService.isRunning && SyncRestart.isWanted(this) -> Status(R.drawable.ic_alert, getString(R.string.home_stopped),
                getString(R.string.home_stopped_detail), pause = Pause.RESUME, problem = true)
            !SmsSyncService.isRunning -> Status(R.drawable.ic_pause, getString(R.string.home_paused),
                soFar?.let { getString(R.string.home_paused_copy, it) } ?: getString(R.string.home_paused_detail), pause = Pause.RESUME, copy = left)
            offline() -> Status(R.drawable.ic_wifi_off, getString(R.string.home_no_wifi),
                getString(R.string.home_no_wifi_detail), R.string.open_wifi, problem = true) { open(Intent(Settings.ACTION_WIFI_SETTINGS)) }
            SmsSyncService.state == SmsSyncService.State.STARTING -> Status(R.drawable.ic_wifi, getString(R.string.home_starting),
                soFar ?: getString(R.string.home_starting_detail), copy = left)
            SmsSyncService.state == SmsSyncService.State.RETRYING -> Status(R.drawable.ic_alert, getString(R.string.home_retrying),
                getString(R.string.home_retrying_detail), problem = true)
            copy != null && copy.first -> Status(R.drawable.ic_chat, getString(R.string.home_copying),
                if (copy.total == 0) getString(R.string.home_copying_detail)
                else getString(R.string.home_copying_count, number(copy.done), number(copy.total)), copy = copy)
            copy != null -> Status(R.drawable.ic_check, if (SmsSyncService.isClientConnected) connectedTo else getString(R.string.home_checking),
                if (copy.total == 0) getString(R.string.home_checking_detail)
                else getString(R.string.home_checking_count, number(copy.done), number(copy.total)), copy = copy)
            SmsSyncService.isClientConnected -> Status(R.drawable.ic_check,
                connectedTo,
                if (seen == null) getString(R.string.home_new_texts) else getString(R.string.home_last_update, seen))
            else -> Status(R.drawable.ic_laptop, getString(R.string.home_waiting, if (macs.size > 1) getString(R.string.your_macs) else macName()),
                when {
                    soFar != null -> getString(R.string.home_waiting_copy, soFar)
                    seen == null -> getString(R.string.home_waiting_detail)
                    else -> getString(R.string.home_waiting_seen, seen)
                }, copy = left)
        }
    }

    private fun home(): () -> Unit {
        val view = ScreenHomeBinding.inflate(layoutInflater, root.screen, true)
        page(view.title)
        for (title in listOf(view.codesTitle, view.status, view.macsHeading, view.optionsHeading)) heading(title)
        view.macs.clipToOutline = true; view.options.clipToOutline = true
        view.codesFix.setOnClickListener { codesFailed = false; place = Place.CODES; update() }
        view.pause.setOnClickListener {
            if (SmsSyncService.isRunning) {
                SyncRestart.setWanted(this, false)
                stopService(Intent(this, SmsSyncService::class.java))
            } else startSync()
        }
        val names = row(view.options, R.drawable.ic_person, R.string.names_row) {
            val on = namesOn()
            prefs.edit().putBoolean(SmsSyncService.NAMES_OFF, on).apply()
            SmsSyncService.announceChange()
            if (!on && !hasAccess(Manifest.permission.READ_CONTACTS)) request(Manifest.permission.READ_CONTACTS)
            render()
        }
        val alerts = row(view.options, R.drawable.ic_bell, R.string.alerts_row, getString(R.string.alerts_detail)) {
            val on = alertsOn()
            prefs.edit().putBoolean(SyncRestart.ALERTS_OFF, on).apply()
            if (!on && !notificationsOn()) request(Manifest.permission.POST_NOTIFICATIONS)
            render()
        }
        val country = row(view.options, R.drawable.ic_globe, R.string.country_row) { place = Place.COUNTRY; update() }
        var listed: Pair<List<AuthManager.PairedMac>, Set<String>>? = null
        return {
            view.codes.isVisible = codesDelayed()
            val now = status()
            view.icon.setImageResource(now.icon)
            view.icon.imageTintList = ColorStateList.valueOf(color(if (now.problem) R.color.attention else R.color.accent))
            view.icon.backgroundTintList = ColorStateList.valueOf(color(if (now.problem) R.color.attention_wash else R.color.accent_wash))
            say(view.status, now.title)
            say(view.detail, now.body)
            view.copied.isVisible = now.copy != null && now.copy.total > 0
            now.copy?.let { view.copied.max = maxOf(1, it.total); view.copied.setProgressCompat(it.done, true) }
            view.fix.isVisible = now.fix != null
            now.fix?.let { view.fix.setText(it) }
            view.fix.setOnClickListener { now.action() }
            val resume = now.pause == Pause.RESUME
            view.pause.isVisible = now.pause != Pause.NONE
            view.pause.setText(if (resume) R.string.resume else R.string.pause)
            view.pause.backgroundTintList = ColorStateList.valueOf(color(if (resume) R.color.button else R.color.fill))
            view.pause.setTextColor(color(if (resume) R.color.on_button else R.color.text_primary))
            view.footnote.isVisible = justSetUp && SmsSyncService.isRunning

            toggle(names, namesOn())
            detail(names, getString(if (namesOn()) R.string.names_on else R.string.names_off))
            toggle(alerts, alertsOn())
            detail(country, prefs.getString("contact_number_region", null)?.let(::countryName) ?: getString(R.string.country_automatic))
            val macs = work.pairings.value?.macs.orEmpty().sortedBy { it.id !in SmsSyncService.connectedMacs }
            val current = macs to SmsSyncService.connectedMacs
            if (current != listed) { listed = current; listMacs(view.macs, macs) }
        }
    }

    private fun listMacs(parent: LinearLayout, macs: List<AuthManager.PairedMac>) {
        parent.removeAllViews()
        for (mac in macs) {
            val name = mac.name ?: getString(R.string.unnamed_mac)
            val row = row(parent, R.drawable.ic_laptop, name, when {
                macs.size == 1 -> null // The status above is already about this Mac.
                mac.id in SmsSyncService.connectedMacs -> getString(R.string.mac_connected)
                mac.seenAt != null -> getString(R.string.mac_seen, ago(mac.seenAt))
                else -> null
            })
            row.remove.isVisible = true
            row.remove.contentDescription = getString(R.string.remove_named, name)
            row.remove.setOnClickListener { confirmRemoval(mac, name) }
        }
        row(parent, R.drawable.ic_plus, R.string.add_mac) { codeExpired = false; cameraFailed = false; place = Place.ADD_MAC; update() }.mark.isVisible = false
    }

    private fun confirmRemoval(mac: AuthManager.PairedMac, name: String) {
        MaterialAlertDialogBuilder(this, R.style.Dialog_Remove).setTitle(getString(R.string.remove_title, name)).setMessage(R.string.remove_detail)
            .setNegativeButton(R.string.cancel, null)
            .setPositiveButton(R.string.remove) { _, _ -> work.revokeMac(mac.id) }.show()
    }

    /** [code] is null for the automatic choice, and [heading] rows only separate the others. */
    private class Country(val title: String, val code: String? = null, val detail: String? = null, val heading: Boolean = false)

    private fun country(): () -> Unit {
        val view = ScreenCountryBinding.inflate(layoutInflater, root.screen, true)
        page(view.title)
        view.back.setOnClickListener { goBack() }
        val chosen = prefs.getString("contact_number_region", null)
        val all = Locale.getISOCountries().map { Country(countryName(it), it) }.sortedWith(compareBy(java.text.Collator.getInstance()) { it.title })
        val sim = ContactNumberAliases.simRegion(this)
        val locales = resources.configuration.locales
        val likely = (listOfNotNull(chosen, sim) + (0 until locales.size()).map { locales[it].country }).distinct()
            .mapNotNull { code -> all.find { it.code == code } }
        fun plain(text: String) = java.text.Normalizer.normalize(text, java.text.Normalizer.Form.NFD).replace(Regex("\\p{M}+"), "").lowercase()
        fun matching(query: String): List<Country> {
            val wanted = plain(query.trim())
            if (wanted.isNotEmpty()) return all.filter { wanted in plain(it.title) }
            return listOf(Country(getString(R.string.country_automatic), detail = sim?.let(::countryName))) +
                (if (likely.isEmpty()) emptyList() else listOf(Country(getString(R.string.country_likely), heading = true)) + likely) +
                Country(getString(R.string.country_all), heading = true) + all
        }
        var items = matching("")
        val adapter = object : BaseAdapter() {
            override fun getCount() = items.size
            override fun getItem(position: Int) = items[position]
            override fun getItemId(position: Int) = position.toLong()
            override fun getViewTypeCount() = 2
            override fun getItemViewType(position: Int) = if (items[position].heading) 1 else 0
            override fun areAllItemsEnabled() = false
            override fun isEnabled(position: Int) = !items[position].heading
            override fun getView(position: Int, old: View?, parent: ViewGroup): View {
                val item = items[position]
                if (item.heading) {
                    val label = old?.let(HeadingItemBinding::bind) ?: HeadingItemBinding.inflate(layoutInflater, parent, false)
                    label.root.text = item.title
                    heading(label.root)
                    return label.root
                }
                val row = old?.let(RowItemBinding::bind) ?: RowItemBinding.inflate(layoutInflater, parent, false)
                row.icon.isVisible = false
                row.title.text = item.title
                detail(row, item.detail)
                row.mark.setImageResource(R.drawable.ic_check)
                row.mark.isVisible = item.code == chosen
                row.root.isActivated = item.code == chosen
                ViewCompat.setStateDescription(row.root, if (item.code == chosen) getString(R.string.selected) else null)
                return row.root
            }
        }
        view.list.adapter = adapter
        view.list.setOnItemClickListener { _, _, position, _ -> chooseCountry(items[position].code, chosen) }
        view.search.doAfterTextChanged {
            items = matching(it?.toString().orEmpty())
            adapter.notifyDataSetChanged()
            view.list.setSelection(0)
            view.list.isVisible = items.isNotEmpty()
            view.empty.isVisible = items.isEmpty()
        }
        return {}
    }

    private fun chooseCountry(code: String?, current: String?) {
        if (code != current) {
            prefs.edit().putString("contact_number_region", code).apply()
            // The country is fixed while sync runs, so restart it.
            if (SmsSyncService.isRunning) {
                stopService(Intent(this, SmsSyncService::class.java))
                ui.postDelayed({ if (!SmsSyncService.isRunning) startSync() }, 500)
            }
        }
        goBack()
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
        ask(listOf(permission))
    }

    private fun ask(wanted: List<String>) {
        permissionPending = true
        try { permissions.launch(wanted.toTypedArray()) }
        catch (_: RuntimeException) { permissionPending = false; finishing = false; openPermissionSettings(wanted.first()) }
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

    private fun namesOn() = hasAccess(Manifest.permission.READ_CONTACTS) && !prefs.getBoolean(SmsSyncService.NAMES_OFF, false)
    private fun alertsOn() = notificationsOn() && !prefs.getBoolean(SyncRestart.ALERTS_OFF, false)
    private fun hasCamera() = packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)
    private fun cameraReady() = hasCamera() && hasAccess(Manifest.permission.CAMERA) && !cameraFailed
    private fun offline() = SmsSyncService.isRunning && SmsSyncService.state == SmsSyncService.State.NO_WIFI
    private fun codesDelayed() = work.pairings.value?.codesDelayed == true
    private fun bluetoothOn() = runCatching { getSystemService(BluetoothManager::class.java).adapter.isEnabled }.getOrDefault(true)
    private fun macName() = work.pairings.value?.macs?.firstOrNull()?.name ?: getString(R.string.your_mac)
    private fun number(value: Int) = java.text.NumberFormat.getIntegerInstance().format(value)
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
            row.mark.isVisible = click != null
            if (parent.background == null) row.root.setPadding(0, row.root.paddingTop, 0, row.root.paddingBottom)
            if (click != null) {
                val attribute = android.util.TypedValue()
                theme.resolveAttribute(android.R.attr.selectableItemBackground, attribute, true)
                row.root.setBackgroundResource(attribute.resourceId)
                row.root.setOnClickListener { click() }
            } else ViewCompat.setScreenReaderFocusable(row.root, true)
        }

    private fun detail(row: RowItemBinding, text: String?) { row.detail.isVisible = text != null; row.detail.text = text }

    /** Makes the whole row act and read as a switch. */
    private fun toggle(row: RowItemBinding, on: Boolean) {
        if (!row.toggle.isVisible) {
            row.toggle.isVisible = true
            row.mark.isVisible = false
            ViewCompat.setAccessibilityDelegate(row.root, object : AccessibilityDelegateCompat() {
                override fun onInitializeAccessibilityNodeInfo(host: View, info: AccessibilityNodeInfoCompat) {
                    super.onInitializeAccessibilityNodeInfo(host, info)
                    info.className = Switch::class.java.name
                    info.isCheckable = true
                    info.isChecked = row.toggle.isChecked
                }
            })
        }
        if (row.toggle.isChecked != on) row.toggle.isChecked = on
    }

    /** Live regions speak only when the text really changes. */
    private fun say(view: TextView, text: String) { if (view.text.toString() != text) view.text = text }

    private fun problem(view: TextView, @StringRes text: Int?) {
        view.isVisible = text != null
        if (text != null) say(view, getString(text))
    }

    private fun page(title: TextView) { pageHeading = title; heading(title) }
    private fun heading(view: View) = ViewCompat.setAccessibilityHeading(view, true)
    private fun color(id: Int) = ContextCompat.getColor(this, id)
    private fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()
    private fun toast(text: String) = Toast.makeText(this, text, Toast.LENGTH_LONG).show()

    // endregion
}
