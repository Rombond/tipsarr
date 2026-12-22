package com.brebond.tipsarr.core.push

import android.Manifest
import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.os.Build
import android.os.Bundle
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.brebond.tipsarr.MainActivity
import com.brebond.tipsarr.R
import com.brebond.tipsarr.core.auth.AccountStore
import com.brebond.tipsarr.core.support.AppSettings
import com.brebond.tipsarr.core.support.stringByName

/** Shows an alert with its title, names and poster, fetched from the person's own server; the generic text otherwise. */
object RichAlert {
    /** Blocking (network, a few seconds at most). */
    @SuppressLint("MissingPermission") // checked just before
    fun show(context: Context, message: AlertMessage) {
        if (Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        PushManager.createChannels(context)
        val details = runCatching {
            val texts = AppSettings.wrap(context) // the language picked in the app
            AlertFetcher(AccountStore(context).accounts, AlertText(texts::stringByName)).complete(message)
        }.getOrNull()

        val open = Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .putExtra("event", message.event).putExtra("id", message.id)
        message.server?.let { open.putExtra("server", it) }
        val tap = PendingIntent.getActivity(context, message.id.hashCode(), open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val body = details?.body ?: message.body
        val builder = NotificationCompat.Builder(context, message.channel ?: PushManager.channel(message.event))
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(details?.title ?: message.title)
            .setContentText(body)
            .setAutoCancel(true)
            .setContentIntent(tap)
            .addExtras(Bundle().apply { putString(RequestAlerts.EXTRA_SERVER, message.server) })
        val poster = details?.poster
        if (poster != null) builder.setLargeIcon(poster)
        // Unfolded: the poster, except for a decline, whose reason can be long.
        if (poster != null && message.event != "request.declined") {
            builder.setStyle(NotificationCompat.BigPictureStyle().bigPicture(poster).bigLargeIcon(null as Bitmap?).setSummaryText(body))
        } else {
            builder.setStyle(NotificationCompat.BigTextStyle().bigText(body))
        }
        // Same tag and id as the system's own alert: a newer alert for one request replaces the earlier one.
        NotificationManagerCompat.from(context).notify(message.tag, 0, builder.build())
    }
}
