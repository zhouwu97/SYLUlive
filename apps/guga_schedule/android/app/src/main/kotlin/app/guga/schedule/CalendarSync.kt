package app.guga.schedule

import android.Manifest
import android.content.ContentProviderOperation
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.BaseColumns._ID
import android.provider.CalendarContract
import android.provider.CalendarContract.Calendars
import android.provider.CalendarContract.Events
import android.provider.CalendarContract.Reminders

internal class CalendarSync(context: Context) {
    private val resolver = context.contentResolver

    companion object {
        val permissions = arrayOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR)
        fun allowed(context: Context) = permissions.all {
            context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
        }
        private const val account = "app.guga.schedule"
        private const val name = "guga-timetable"
        private const val zone = "Asia/Shanghai"
    }

    private fun syncUri(uri: Uri): Uri = uri.buildUpon()
        .appendQueryParameter(CalendarContract.CALLER_IS_SYNCADAPTER, "true")
        .appendQueryParameter(Calendars.ACCOUNT_NAME, account)
        .appendQueryParameter(Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL)
        .build()

    private fun owns(id: Long): Boolean = resolver.query(
        Calendars.CONTENT_URI, arrayOf(_ID),
        "$_ID=? AND ${Calendars.ACCOUNT_NAME}=? AND ${Calendars.ACCOUNT_TYPE}=? AND ${Calendars.NAME}=?",
        arrayOf(id.toString(), account, CalendarContract.ACCOUNT_TYPE_LOCAL, name), null,
    )!!.use { it.moveToFirst() }

    private fun create(): Long {
        val values = ContentValues().apply {
            put(Calendars.ACCOUNT_NAME, account)
            put(Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL)
            put(Calendars.NAME, name)
            put(Calendars.CALENDAR_DISPLAY_NAME, "咕嘎课程表")
            put(Calendars.CALENDAR_COLOR, 0xff3478f6.toInt())
            put(Calendars.CALENDAR_ACCESS_LEVEL, Calendars.CAL_ACCESS_OWNER)
            put(Calendars.OWNER_ACCOUNT, account)
            put(Calendars.CALENDAR_TIME_ZONE, zone)
            put(Calendars.VISIBLE, 1)
            put(Calendars.SYNC_EVENTS, 1)
        }
        return ContentUris.parseId(resolver.insert(syncUri(Calendars.CONTENT_URI), values)!!)
    }

    private fun remove(id: Long) {
        resolver.delete(ContentUris.withAppendedId(syncUri(Calendars.CONTENT_URI), id), null, null)
    }

    private data class StoredEvent(val id: Long, val fields: Map<String, Any>)

    private fun events(calendar: Long): Map<String, StoredEvent> {
        val columns = arrayOf(
            _ID, Events.SYNC_DATA1, Events.TITLE, Events.EVENT_LOCATION,
            Events.DESCRIPTION, Events.DTSTART, Events.DTEND, Events.HAS_ALARM,
        )
        return resolver.query(
            Events.CONTENT_URI, columns,
            "${Events.CALENDAR_ID}=? AND ${Events.DELETED}=0 AND ${Events.SYNC_DATA1} IS NOT NULL",
            arrayOf(calendar.toString()), null,
        )!!.use { cursor ->
            buildMap {
                while (cursor.moveToNext()) {
                    put(cursor.getString(1), StoredEvent(cursor.getLong(0), mapOf(
                        "title" to cursor.getString(2).orEmpty(),
                        "location" to cursor.getString(3).orEmpty(),
                        "teacher" to cursor.getString(4).orEmpty(),
                        "start" to cursor.getLong(5),
                        "end" to cursor.getLong(6),
                        "hasAlarm" to (cursor.getInt(7) != 0),
                    )))
                }
            }
        }
    }

    fun handle(action: String?, args: Map<*, *>): Any? {
        val id = (args["id"] as? String)?.toLongOrNull()?.takeIf(::owns)
        return when (action) {
            "snapshot" -> mapOf("id" to id?.toString(), "events" to
                (id?.let { events(it).mapValues { entry -> entry.value.fields } } ?: emptyMap()))
            "remove" -> { if (id != null) remove(id); null }
            "apply" -> apply(id, args).toString()
            else -> error("unknown calendar action")
        }
    }

    private fun apply(owned: Long?, args: Map<*, *>): Long {
        val id = owned ?: create()
        val eventUri = syncUri(Events.CONTENT_URI)
        try {
            val existing = if (owned == null) emptyMap() else events(id)
            val operations = arrayListOf<ContentProviderOperation>()
            for (key in args["delete"] as List<*>) {
                val before = existing[key] ?: continue
                operations.add(ContentProviderOperation.newDelete(
                    ContentUris.withAppendedId(eventUri, before.id),
                ).build())
            }
            for ((key, payload) in args["upsert"] as Map<*, *>) {
                val data = payload as Map<*, *>
                val before = existing[key]
                val values = ContentValues().apply {
                    put(Events.CALENDAR_ID, id)
                    put(Events.SYNC_DATA1, key as String)
                    put(Events.TITLE, data["title"] as String)
                    put(Events.EVENT_LOCATION, data["location"] as String)
                    put(Events.DESCRIPTION, data["teacher"] as String)
                    put(Events.DTSTART, (data["start"] as Number).toLong())
                    put(Events.DTEND, (data["end"] as Number).toLong())
                    put(Events.EVENT_TIMEZONE, zone)
                    put(Events.EVENT_END_TIMEZONE, zone)
                    put(Events.HAS_ALARM, 0)
                }
                val op = if (before == null) ContentProviderOperation.newInsert(eventUri)
                else {
                    if (before.fields["hasAlarm"] == true) {
                        operations.add(ContentProviderOperation.newDelete(Reminders.CONTENT_URI)
                            .withSelection("${Reminders.EVENT_ID}=?", arrayOf(before.id.toString())).build())
                    }
                    ContentProviderOperation.newUpdate(ContentUris.withAppendedId(eventUri, before.id))
                }
                operations.add(op.withValues(values).build())
            }
            // 控制每个 Binder 事务中的事件数量。
            operations.chunked(200).forEach { resolver.applyBatch(CalendarContract.AUTHORITY, ArrayList(it)) }
        } catch (error: Exception) {
            if (owned == null) remove(id)
            throw error
        }
        return id
    }
}
