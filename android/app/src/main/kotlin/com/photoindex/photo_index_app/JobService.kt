package com.photoindex.photo_index_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder

/**
 * 通知通道与「完成」提示的公共入口。
 * 进度通道 + 完成通道都在这儿建，MainActivity 和 JobService 共用一份，避免 id 对不上。
 */
object JobNotify {
    const val CH = "job_progress_v2"      // 进度：默认级别，看得见、不吵
    const val CH_DONE = "job_done"        // 完成：高优先级，会弹横幅
    const val ID = 1001
    const val ID_DONE = 1002
    private const val LEGACY_CH = "job_progress"  // 老版本那条静默通道

    private fun m(ctx: Context) = ctx.getSystemService(NotificationManager::class.java)

    fun ensureChannels(ctx: Context) {
        if (Build.VERSION.SDK_INT < 26) return
        val nm = m(ctx)
        if (nm.getNotificationChannel(CH) == null) {
            val c = NotificationChannel(CH, "任务进度", NotificationManager.IMPORTANCE_DEFAULT)
            c.description = "备份、导出、识别人脸等长时间任务的进度，任务结束自动收起"
            c.setShowBadge(false)
            c.enableVibration(false)
            c.setSound(null, null)
            nm.createNotificationChannel(c)
        }
        if (nm.getNotificationChannel(CH_DONE) == null) {
            val d = NotificationChannel(CH_DONE, "任务完成", NotificationManager.IMPORTANCE_HIGH)
            d.description = "任务做完时提醒一句，点一下回到应用"
            d.setShowBadge(true)
            nm.createNotificationChannel(d)
        }
        // 老版本留下的静默通道，删掉，免得通知设置里出现两条重复项
        runCatching { nm.deleteNotificationChannel(LEGACY_CH) }
    }

    fun tapIntent(ctx: Context): PendingIntent = PendingIntent.getActivity(
        ctx, 0, Intent(ctx, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    )

    fun builder(ctx: Context, ch: String): Notification.Builder =
        if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, ch)
        else @Suppress("DEPRECATION") Notification.Builder(ctx)

    /** 任务做完补一条提示：切在别的应用里也能看见，点一下回到应用 */
    fun postDone(ctx: Context, title: String, text: String) {
        if (text.isEmpty()) return
        ensureChannels(ctx)
        val n = builder(ctx, CH_DONE)
            .setContentTitle(title.ifEmpty { "菜鱼照片小助手" })
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(tapIntent(ctx))
        m(ctx).notify(ID_DONE, n.build())
    }
}

/**
 * 后台任务的前台通知：下拉通知栏能看到「正在做什么 / 到第几张」，
 * 点一下就回到应用。任务结束自动收起。
 *
 * 两个坑（都踩过）：
 * 1. 通道重要级别建好就改不了，换成 IMPORTANCE_DEFAULT 必须用新 channel id，
 *    否则老用户手机上还是那条「静默」通道，通知被折叠甚至完全不显示。
 * 2. Android 12+ 前台通知默认会被压着最多 10 秒，短任务等于没提示，
 *    要显式 setForegroundServiceBehavior(FOREGROUND_SERVICE_IMMEDIATE)。
 */
class JobService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val title = intent?.getStringExtra("title") ?: "菜鱼照片小助手"
        val text = intent?.getStringExtra("text") ?: ""
        val done = intent?.getIntExtra("done", 0) ?: 0
        val total = intent?.getIntExtra("total", 0) ?: 0
        val stop = intent?.getBooleanExtra("stop", false) == true
        val finish = intent?.getBooleanExtra("finish", false) == true
        JobNotify.ensureChannels(this)

        if (stop || finish) {
            if (Build.VERSION.SDK_INT >= 24) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION") stopForeground(true)
            }
            stopSelf()
            if (finish) JobNotify.postDone(this, title, text)
            return START_NOT_STICKY
        }

        val b = JobNotify.builder(this, JobNotify.CH)
        b.setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setOngoing(true)
            .setAutoCancel(false)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setContentIntent(JobNotify.tapIntent(this))
        if (Build.VERSION.SDK_INT >= 26) {
            b.setCategory(Notification.CATEGORY_PROGRESS)
        }
        if (Build.VERSION.SDK_INT >= 31) {
            // 不设这一句，Android 12+ 会压着通知最多 10 秒不显示
            b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        if (total > 0) {
            val pct = Math.round(done * 100f / total).coerceIn(0, 100)
            b.setProgress(100, pct, false)
            b.setSubText("$pct%")
        } else {
            b.setProgress(0, 0, true)
        }
        startForeground(JobNotify.ID, b.build())
        return START_NOT_STICKY
    }
}
