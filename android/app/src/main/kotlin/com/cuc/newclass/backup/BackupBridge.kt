package com.cuc.newclass.backup

import com.cuc.newclass.friends.QrPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

internal class BackupBridge : QrPlugin(
    channelName = "newclass/backup",
    requestBase = 6250,
    label = "个人设置",
    imageName = "newclass-设置.png",
    readError = "未识别到个人设置二维码，请使用清晰原图",
    defaultError = "invalid",
    cancelledSave = false,
) {
    override fun acceptCode(text: String) = SettingsQr.checkPrefix(text)

    override fun errorCode(error: Throwable) =
        (error as? SettingsQr.Failure)?.code ?: super.errorCode(error)

    override fun handleOther(call: MethodCall, reply: MethodChannel.Result) {
        when (call.method) {
            "generate" -> background(reply, null) {
                render(SettingsQr.encode(requireNotNull(call.argument<String>("document")), call.argument("password")))
            }
            "decode" -> background(reply, null) {
                SettingsQr.decode(requireNotNull(call.argument<String>("code")), call.argument("password"))
            }
            else -> reply.notImplemented()
        }
    }
}
