package com.cuc.newclass.update

import android.content.Context
import android.os.SystemClock
import androidx.work.Worker
import androidx.work.WorkerParameters
import java.io.IOException
import java.util.concurrent.CancellationException

class UpdateWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    @Volatile private var transfer: UpdateTransfer? = null

    override fun onStopped() {
        transfer?.stop()
    }

    // A replaced Worker can still be unwinding its connection when its successor starts.
    override fun doWork(): Result = synchronized(writer) {
        val context = applicationContext
        val spec = UpdateJobs.current(context, id) ?: return Result.success()
        var host = ""
        var sampleTime = 0L
        var sampleBytes = 0L
        fun checkCurrent() {
            if (isStopped || UpdateJobs.current(context, id) == null) throw CancellationException()
        }
        try {
            val download = UpdateTransfer(spec, UpdateJobs.directory(context), ::checkCurrent,
                progress = { route, bytes, verifying ->
                    val now = SystemClock.elapsedRealtime()
                    val elapsed = now - sampleTime
                    val reset = host != route || bytes < sampleBytes
                    if (reset || verifying || elapsed >= 800) {
                        host = route
                        val speed = if (reset || verifying) 0L else (bytes - sampleBytes) * 1000 / elapsed
                        UpdateJobs.report(context, id, if (verifying) "verifying" else "downloading", host, speed)
                        sampleTime = now
                        sampleBytes = bytes
                    }
                })
            transfer = download
            val apk = download.download()
            checkCurrent()
            val failure = UpdateJobs.archiveError(context, spec, apk)
            if (failure != null) {
                apk.delete()
                UpdateJobs.report(context, id, "failed", host, archiveError = failure)
                return Result.failure()
            }
            UpdateJobs.report(context, id, "ready", host)
            Result.success()
        } catch (_: CancellationException) {
            Result.success()
        } catch (e: Exception) {
            if (isStopped) return Result.success()
            if (e is IOException && runAttemptCount < 2) {
                UpdateJobs.report(context, id, "retrying", host)
                Result.retry()
            } else {
                UpdateJobs.report(context, id, "failed", host, error = "下载或校验失败，请检查网络、存储空间或更换线路")
                Result.failure()
            }
        } finally {
            transfer = null
        }
    }

    private companion object { val writer = Any() }
}
