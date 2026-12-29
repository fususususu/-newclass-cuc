package com.cuc.newclass.backup

import com.cuc.newclass.friends.QrPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

internal class CloudQr : QrPlugin(
    channelName = "newclass/cloudQr",
    requestBase = 6370,
    label = "课表配对",
    imageName = "课表配对.png",
    readError = "未识别到有效的配对二维码",
    defaultError = "cloudQr",
) {
    override fun acceptCode(text: String): String {
        require(text.length in 44..150)
        return text
    }
    override fun handleOther(call: MethodCall, reply: MethodChannel.Result) = reply.notImplemented()
}
