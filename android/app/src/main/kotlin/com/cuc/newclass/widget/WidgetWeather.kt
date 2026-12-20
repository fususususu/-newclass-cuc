package com.cuc.newclass.widget

import org.json.JSONObject
import java.time.LocalDateTime
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import kotlin.math.roundToInt

internal data class WidgetWeather(
    val summary: String,
    val forecast: String,
    val detail: String,
    val updated: String,
    val stale: Boolean,
    val refreshAt: Long,
    val catAccessory: String = "",
) {
    companion object {
        private fun sky(code: Int) = when (code) {
            0 -> "晴"
            1 -> "晴间多云"
            2 -> "多云"
            3 -> "阴"
            45, 48 -> "雾"
            51, 53, 55 -> "毛毛雨"
            56, 57, 66, 67 -> "冻雨"
            61, 63 -> "雨"
            65, 82 -> "大雨"
            71, 73, 75, 77, 85, 86 -> "雪"
            80, 81 -> "阵雨"
            95, 96, 99 -> "雷雨"
            else -> "天气未知"
        }

        private fun number(value: Any?, min: Int = -90, max: Int = 65) = (value as? Number)?.toDouble()
            ?.takeIf { it.isFinite() && it >= min && it <= max }?.roundToInt()

        // Same local wall clock, freshness and observation expiry as CampusForecast.
        fun from(raw: String?, now: ZonedDateTime): WidgetWeather? = runCatching {
            val cache = JSONObject(raw ?: return null)
            val data = cache.getJSONObject("data")
            if (data.getInt("utc_offset_seconds") != 28800) return null
            val current = data.getJSONObject("current")
            val fetched = LocalDateTime.parse(cache.getString("fetchedAt")).atZone(now.zone)
            val observed = LocalDateTime.parse(current.getString("time")).atZone(now.zone)
            val expires = observed.plusHours(24)
            if (fetched > now || observed > now || now >= expires) return null
            val freshUntil = minOf(fetched.plusHours(1), observed.plusMinutes(75),
                observed.toLocalDate().plusDays(1).atStartOfDay(now.zone))
            val stale = now >= freshUntil
            val temp = number(current.opt("temperature_2m")) ?: return null
            val daily = data.getJSONObject("daily")
            val index = if (observed.toLocalDate() == now.toLocalDate()) 0 else 1
            if (daily.getJSONArray("time").getString(index) != now.toLocalDate().toString()) return null
            fun dailyNumber(key: String) = daily.optJSONArray(key)?.opt(index)
            val low = number(dailyNumber("temperature_2m_min")) ?: return null
            val high = number(dailyNumber("temperature_2m_max")) ?: return null
            if (low > high) return null
            val rain = number(dailyNumber("precipitation_probability_max"), 0, 100)
            val humidity = number(current.opt("relative_humidity_2m"), 0, 100)
            val feel = number(current.opt("apparent_temperature"))
            val stamp = observed.format(DateTimeFormatter.ofPattern("M/d HH:mm"))
            WidgetWeather(
                summary = "$temp°C · ${sky(current.optInt("weather_code", -1))}",
                forecast = "今日 $low~$high°C" + (rain?.let { " · 降水 $it%" } ?: ""),
                detail = listOfNotNull(feel?.let { "体感 $it°C" }, humidity?.let { "湿度 $it%" }).joinToString(" · "),
                updated = if (stale) "$stamp 缓存" else "$stamp 观测",
                stale = stale,
                catAccessory = when (current.optInt("weather_code", -1)) {
                    51, 53, 55, 61, 63, 65, 80, 81, 82, 95, 96, 99 -> "撑起小伞"
                    56, 57, 66, 67, 71, 73, 75, 77, 85, 86 -> "围上围巾"
                    else -> when {
                        current.optDouble("temperature_2m") <= 5 -> "围上围巾"
                        current.optDouble("temperature_2m") >= 30 -> "摇扇纳凉"
                        current.optInt("weather_code", -1) == 0 && current.optInt("is_day", 1) != 0 -> "晒太阳"
                        else -> ""
                    }
                },
                refreshAt = (if (stale) expires else freshUntil).toInstant().toEpochMilli(),
            )
        }.getOrNull()
    }
}
