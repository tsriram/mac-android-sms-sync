package com.smsync

import android.content.ContentProvider
import android.content.ContentResolver
import android.content.ContentValues
import android.content.pm.ProviderInfo
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.net.Uri
import android.os.Bundle
import android.os.CancellationSignal
import android.test.mock.MockContentResolver
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** Runs the real queries against an in-memory SMS table. The phone's own messages are never read. */
@RunWith(AndroidJUnit4::class)
class SmsReaderTest {
    private class FakeSms : ContentProvider() {
        val db: SQLiteDatabase = SQLiteDatabase.create(null).apply {
            execSQL("CREATE TABLE sms (_id INTEGER PRIMARY KEY, address TEXT, body TEXT, date INTEGER, type INTEGER, read INTEGER)")
        }
        var honorsLimit = true
        override fun query(uri: Uri, projection: Array<String>?, args: Bundle?, signal: CancellationSignal?): Cursor =
            db.query("sms", projection, args?.getString(ContentResolver.QUERY_ARG_SQL_SELECTION),
                args?.getStringArray(ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS), null, null,
                args?.getString(ContentResolver.QUERY_ARG_SQL_SORT_ORDER),
                args?.getInt(ContentResolver.QUERY_ARG_LIMIT, 0)?.takeIf { it > 0 && honorsLimit }?.toString())
        override fun query(uri: Uri, projection: Array<String>?, selection: String?, args: Array<String>?, order: String?): Cursor =
            db.query("sms", projection, selection, args, null, null, order)
        override fun onCreate() = true
        override fun getType(uri: Uri): String? = null
        override fun insert(uri: Uri, values: ContentValues?): Uri? = null
        override fun delete(uri: Uri, selection: String?, args: Array<String>?) = 0
        override fun update(uri: Uri, values: ContentValues?, selection: String?, args: Array<String>?) = 0
    }

    private val sms = FakeSms()
    private lateinit var reader: SmsReader

    @Before fun setUp() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        sms.attachInfo(context, ProviderInfo().apply { authority = "sms" })
        reader = SmsReader(MockContentResolver(context).apply { addProvider("sms", sms) })
    }

    @After fun tearDown() = sms.db.close()

    private fun add(id: Long, type: Int?, body: String? = "message $id") {
        sms.db.insertOrThrow("sms", null, ContentValues().apply {
            put("_id", id); put("address", "+1555${id % 2000}"); put("body", body); put("date", id / 3); put("type", type); put("read", 1)
        })
    }

    @Test fun draftsAreHiddenAndUnsentMessagesKeepTheirState() {
        for (type in 1..6) add(type.toLong(), type)
        add(7, null, null) // Some phones store rows with missing values.
        val expected = listOf(1, 2, 4, 5, 6, 0)
        assertEquals(expected, reader.syncPage(0, null, 200).messages.map { it.type })
        assertEquals(expected.toSet(), reader.recentMessages().map { it.type }.toSet())
        assertEquals(6, reader.getAllSms().size)
        assertEquals(6, reader.getTotalCount())
    }

    @Test fun aLargeHistoryPagesWithoutGapsWhileItChanges() {
        val count = 50_000L
        sms.db.beginTransaction()
        try {
            for (id in 1..count) add(id, if (id % 100 == 0L) 3 else 1)
            sms.db.setTransactionSuccessful()
        } finally { sms.db.endTransaction() }

        for (honored in listOf(true, false)) {
            sms.honorsLimit = honored // Some phones ignore the limit.
            val seen = ArrayList<Long>()
            var after = 0L
            var upper: Long? = null
            while (true) {
                val page = reader.syncPage(after, upper, 200)
                assertTrue(page.messages.size <= 200)
                seen += page.messages.map { it.id }
                if (!page.hasMore) break
                if (after == 0L && honored) {
                    add(count + 1, 1) // Arrives after the boundary was fixed.
                    sms.db.delete("sms", "_id = 30001", null)
                }
                after = page.next
                upper = page.upper
            }
            val last = if (honored) count else count + 1
            assertEquals((1..last).filter { it % 100 != 0L && it != 30_001L }, seen)
            assertEquals(count + 1, reader.recentMessages().maxOf { it.id })
        }
        assertEquals(990, reader.countUpTo(1_000))
        assertEquals(49_500, reader.getTotalCount()) // One arrival and one deletion.
    }
}
