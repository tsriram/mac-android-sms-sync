package com.smsync

import com.google.i18n.phonenumbers.NumberParseException
import com.google.i18n.phonenumbers.PhoneNumberUtil

/** Called on the request worker, using the country explicitly selected by the user. */
object ContactNumberAliases {
    /** One key for every spelling of a valid number, or null for sender IDs and short codes. */
    fun conversationKey(address: String, region: String?): String? =
        aliases(address, region, keepSame = true).firstOrNull()

    /** The user's choice, otherwise the country of the phone's SIM. A roaming network is never used. */
    fun region(context: android.content.Context): String? {
        context.getSharedPreferences("smsync_prefs", android.content.Context.MODE_PRIVATE)
            .getString("contact_number_region", null)?.let { return it }
        return simRegion(context)
    }

    fun simRegion(context: android.content.Context): String? {
        val phone = context.getSystemService(android.telephony.TelephonyManager::class.java) ?: return null
        return runCatching { phone.simCountryIso }.getOrNull()
            ?.uppercase(java.util.Locale.ROOT)?.takeIf { it.length == 2 }
    }

    fun aliases(number: String, region: String?, keepSame: Boolean = false): List<String> {
        val input = number.trim()
        // Do not turn sender IDs, extensions, service codes, or malformed '+' into names.
        if (!input.matches(Regex("\\+?[0-9 ().-]+"))) return emptyList()
        val util = PhoneNumberUtil.getInstance()
        val country = region?.takeIf { it in util.supportedRegions }
        if (!input.startsWith("+") && country == null) return emptyList()
        return try {
            val parsed = util.parse(input, country ?: "ZZ")
            if (!util.isValidNumber(parsed) || parsed.hasExtension()) return emptyList()
            val aliases = mutableListOf(util.format(parsed, PhoneNumberUtil.PhoneNumberFormat.E164))
            // Never attach a foreign number's national spelling to this phone's region.
            if (country != null && util.isValidNumberForRegion(parsed, country)) {
                aliases.add(util.format(parsed, PhoneNumberUtil.PhoneNumberFormat.NATIONAL))
            }
            aliases.distinct().filter { keepSame || it != number }
        } catch (_: NumberParseException) { emptyList() }
    }
}
