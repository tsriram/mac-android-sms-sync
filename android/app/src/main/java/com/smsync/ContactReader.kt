package com.smsync

import android.content.ContentResolver
import android.provider.ContactsContract
import com.smsync.models.Contact

class ContactReader(
    private val contentResolver: ContentResolver,
    private val region: () -> String? = { null }
) {

    fun getAllContacts(): List<Contact> {
        val contacts = mutableListOf<Contact>()
        val country = region() // One consistent setting for this complete snapshot.
        val uri = ContactsContract.CommonDataKinds.Phone.CONTENT_URI
        val projection = arrayOf(
            ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
            ContactsContract.CommonDataKinds.Phone.NUMBER
        )

        val cursor = contentResolver.query(uri, projection, null, null, null) ?: throw java.io.IOException("Contacts provider unavailable")

        cursor.use {
            if (!it.moveToFirst()) return contacts
            do {
                val name = it.getString(it.getColumnIndexOrThrow(ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME))
                val number = it.getString(it.getColumnIndexOrThrow(ContactsContract.CommonDataKinds.Phone.NUMBER))
                // An unusable number cannot match a sender; skip that row, not every name.
                if (!name.isNullOrBlank() && !number.isNullOrBlank() && number.length <= ProtocolLimits.CONTACT_CHARS) {
                    if (contacts.size >= ProtocolLimits.CONTACTS) break
                    contacts.add(Contact(name = ProtocolLimits.clip(name, ProtocolLimits.CONTACT_CHARS), number = number, aliases = ContactNumberAliases.aliases(number, country)))
                }
            } while (it.moveToNext())
        }
        return contacts
    }
}