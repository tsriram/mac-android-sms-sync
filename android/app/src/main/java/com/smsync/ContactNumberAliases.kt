package com.smsync

import com.google.i18n.phonenumbers.NumberParseException
import com.google.i18n.phonenumbers.PhoneNumberUtil

/** Called on the request worker, using the country explicitly selected by the user. */
object ContactNumberAliases {
    fun aliases(number: String, region: String?): List<String> {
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
            aliases.distinct().filter { it != number }
        } catch (_: NumberParseException) { emptyList() }
    }
}
