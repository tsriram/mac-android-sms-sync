package com.smsync

import android.content.ContentResolver
import android.database.Cursor
import android.provider.Telephony
import com.smsync.models.SmsMessage

class SmsReader(private val contentResolver: ContentResolver) {

    data class SyncPage(val messages: List<SmsMessage>, val upper: Long, val next: Long, val hasMore: Boolean)

    // Each successful page is authoritative for (after, next]. The upper bound
    // freezes pagination membership; mutations behind the cursor are reconciled next pass.
    fun syncPage(after: Long, upper: Long?, limit: Int): SyncPage {
        val boundary = upper ?: contentResolver.query(Telephony.Sms.CONTENT_URI,
            arrayOf(Telephony.Sms._ID), null, null, "${Telephony.Sms._ID} DESC")
            ?.use { if (it.moveToFirst()) it.getLong(0) else 0L }
            ?: throw java.io.IOException("SMS provider unavailable")
        require(after >= 0 && boundary >= after && limit in 1..500)
        val messages = mutableListOf<SmsMessage>()
        val projection = arrayOf(Telephony.Sms._ID, Telephony.Sms.ADDRESS, Telephony.Sms.BODY,
            Telephony.Sms.DATE, Telephony.Sms.TYPE, Telephony.Sms.READ)
        val arguments = android.os.Bundle().apply {
            putString(ContentResolver.QUERY_ARG_SQL_SELECTION, "${Telephony.Sms._ID} > ? AND ${Telephony.Sms._ID} <= ?")
            putStringArray(ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, arrayOf(after.toString(), boundary.toString()))
            putString(ContentResolver.QUERY_ARG_SQL_SORT_ORDER, "${Telephony.Sms._ID} ASC")
            putInt(ContentResolver.QUERY_ARG_LIMIT, limit + 1)
        }
        val cursor = contentResolver.query(Telephony.Sms.CONTENT_URI, projection, arguments, null)
            ?: throw java.io.IOException("SMS provider unavailable")
        var more = false
        cursor.use {
            while (it.moveToNext()) {
                if (messages.size == limit) { more = true; break }
                val message = SmsMessage(it.getLong(0), it.getString(1) ?: "", it.getString(2) ?: "",
                    it.getLong(3), it.getInt(4), it.getInt(5) == 1)
                // Do not authorize deletion if an OEM provider ignored the selection/order.
                if (message.id <= (messages.lastOrNull()?.id ?: after) || message.id > boundary)
                    throw java.io.IOException("SMS provider returned an invalid page")
                messages.add(message)
            }
        }
        return SyncPage(messages, boundary, if (more) messages.last().id else boundary, more)
    }

    fun recentMessages(): List<SmsMessage> {
        val projection = arrayOf(Telephony.Sms._ID, Telephony.Sms.ADDRESS, Telephony.Sms.BODY,
            Telephony.Sms.DATE, Telephony.Sms.TYPE, Telephony.Sms.READ)
        val arguments = android.os.Bundle().apply {
            putString(ContentResolver.QUERY_ARG_SQL_SORT_ORDER, "${Telephony.Sms.DATE} DESC, ${Telephony.Sms._ID} DESC")
            putInt(ContentResolver.QUERY_ARG_LIMIT, 200)
        }
        val cursor = contentResolver.query(Telephony.Sms.CONTENT_URI, projection, arguments, null)
            ?: throw java.io.IOException("SMS provider unavailable")
        val messages = mutableListOf<SmsMessage>()
        cursor.use {
            while (messages.size < 200 && it.moveToNext()) {
                messages.add(SmsMessage(it.getLong(0), it.getString(1) ?: "", it.getString(2) ?: "",
                    it.getLong(3), it.getInt(4), it.getInt(5) == 1))
            }
        }
        return messages
    }

    fun getAllSms(offset: Int = 0, limit: Int = 500): List<SmsMessage> {
        val messages = mutableListOf<SmsMessage>()
        val uri = Telephony.Sms.CONTENT_URI
        val projection = arrayOf(
            Telephony.Sms._ID,
            Telephony.Sms.ADDRESS,
            Telephony.Sms.BODY,
            Telephony.Sms.DATE,
            Telephony.Sms.TYPE,
            Telephony.Sms.READ
        )

        val cursor: Cursor? = contentResolver.query(
            uri,
            projection,
            null,
            null,
            "${Telephony.Sms.DATE} DESC"
        )

        cursor?.use {
            it.moveToPosition(offset - 1)
            var count = 0
            while (it.moveToNext() && count < limit) {
                val id = it.getLong(it.getColumnIndexOrThrow(Telephony.Sms._ID))
                val address = it.getString(it.getColumnIndexOrThrow(Telephony.Sms.ADDRESS)) ?: ""
                val body = it.getString(it.getColumnIndexOrThrow(Telephony.Sms.BODY)) ?: ""
                val date = it.getLong(it.getColumnIndexOrThrow(Telephony.Sms.DATE))
                val type = it.getInt(it.getColumnIndexOrThrow(Telephony.Sms.TYPE))
                val read = it.getInt(it.getColumnIndexOrThrow(Telephony.Sms.READ)) == 1

                messages.add(SmsMessage(id, address, body, date, type, read))
                count++
            }
        }

        return messages
    }

    fun getSmsSince(timestamp: Long): List<SmsMessage> {
        val messages = mutableListOf<SmsMessage>()
        val uri = Telephony.Sms.CONTENT_URI
        val projection = arrayOf(
            Telephony.Sms._ID,
            Telephony.Sms.ADDRESS,
            Telephony.Sms.BODY,
            Telephony.Sms.DATE,
            Telephony.Sms.TYPE,
            Telephony.Sms.READ
        )

        val cursor: Cursor? = contentResolver.query(
            uri,
            projection,
            "${Telephony.Sms.DATE} > ?",
            arrayOf(timestamp.toString()),
            "${Telephony.Sms.DATE} ASC"
        )

        cursor?.use {
            while (it.moveToNext()) {
                val id = it.getLong(it.getColumnIndexOrThrow(Telephony.Sms._ID))
                val address = it.getString(it.getColumnIndexOrThrow(Telephony.Sms.ADDRESS)) ?: ""
                val body = it.getString(it.getColumnIndexOrThrow(Telephony.Sms.BODY)) ?: ""
                val date = it.getLong(it.getColumnIndexOrThrow(Telephony.Sms.DATE))
                val type = it.getInt(it.getColumnIndexOrThrow(Telephony.Sms.TYPE))
                val read = it.getInt(it.getColumnIndexOrThrow(Telephony.Sms.READ)) == 1

                messages.add(SmsMessage(id, address, body, date, type, read))
            }
        }

        return messages
    }

    fun getTotalCount(): Int {
        val uri = Telephony.Sms.CONTENT_URI
        val cursor: Cursor? = contentResolver.query(
            uri,
            arrayOf(Telephony.Sms._ID),
            null,
            null,
            null
        )
        return cursor?.use { it.count } ?: 0
    }

    fun getLatestTimestamp(): Long {
        val uri = Telephony.Sms.CONTENT_URI
        val cursor: Cursor? = contentResolver.query(
            uri,
            arrayOf(Telephony.Sms.DATE),
            null,
            null,
            "${Telephony.Sms.DATE} DESC"
        )
        return cursor?.use {
            if (it.moveToFirst()) it.getLong(0) else 0L
        } ?: 0L
    }
}
