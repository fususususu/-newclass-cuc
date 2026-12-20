package com.cuc.newclass.widget

import org.json.JSONObject

internal data class WidgetStyle(
    val palette: String,
    val opacity: Int,
    val showTomorrow: Boolean,
    val font: Int = 100,
    val radius: Int = 23,
    val mode: String = "card",
    val image: String? = null,
    val weather: Boolean = true,
    val tasks: Boolean = true,
    val trend: Boolean = true,
) {
    val textOnly get() = mode == "text"
    val scale get() = font / 100f

    companion object {
        const val KEY = "widget_style_v3"
        fun key(id: Int) = "${KEY}_$id"

        // Existing controls still write the original three global keys. Only an
        // explicitly saved instance is independent from subsequent global changes.
        fun from(data: Map<String, *>, id: Int? = null): WidgetStyle {
            fun json(key: String) = (data[key] as? String)?.let { runCatching { JSONObject(it) }.getOrNull() }
            val local = id?.let { json(key(it)) }
            val extra = local ?: json(KEY)
            val image = (extra?.opt("image") as? String)?.takeIf { it.length in 1..131072 }
            return WidgetStyle(
                palette = local?.opt("palette") as? String ?: data["widget_palette"] as? String ?: "system",
                opacity = (local?.opt("opacity") as? Int ?: data["widget_opacity"] as? Int ?: 100).coerceIn(0, 100),
                showTomorrow = local?.opt("tomorrow") as? Boolean ?: data["widget_show_tomorrow"] as? Boolean ?: true,
                font = (extra?.opt("font") as? Int ?: 100).coerceIn(80, 130),
                radius = (extra?.opt("radius") as? Int)?.takeIf { it in listOf(0, 12, 23, 32) } ?: 23,
                mode = when (extra?.opt("mode")) {
                    "image" -> if (image != null) "image" else "card"
                    "text" -> "text"
                    else -> "card"
                },
                image = image,
                weather = extra?.opt("weather") as? Boolean ?: true,
                tasks = extra?.opt("tasks") as? Boolean ?: true,
                trend = extra?.opt("trend") as? Boolean ?: true,
            )
        }
    }
}
