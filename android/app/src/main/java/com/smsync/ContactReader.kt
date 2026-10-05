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
                if ((name?.length ?: 0) > 512 || (number?.length ?: 0) > 512) throw ProtocolLimits.Exceeded()
                if (!name.isNullOrBlank() && !number.isNullOrBlank()) {
                    if (contacts.size >= ProtocolLimits.CONTACTS) throw ProtocolLimits.Exceeded()
                    contacts.add(Contact(name = name, number = number, aliases = ContactNumberAliases.aliases(number, country)))
                }
            } while (it.moveToNext())
        }
        return contacts
    }
}