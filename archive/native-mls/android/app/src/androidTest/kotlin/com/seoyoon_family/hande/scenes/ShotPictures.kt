// 장면에 쓰는 그림 두 장(ShotRunner). 사진 파일을 저장소에 넣지 않고 찍을 때 그린다. 색과 모양은 iOS `ShotPictures` 와 같다.
package com.seoyoon_family.hande.scenes

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Shader
import android.os.SystemClock
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import com.seoyoon_family.hande.core.LinkPreview
import com.seoyoon_family.hande.core.LinkPreviews
import com.seoyoon_family.hande.core.OkHttpTransport
import com.seoyoon_family.hande.core.PreviewCache
import com.seoyoon_family.hande.core.PreviewSites
import kotlinx.coroutines.flow.MutableStateFlow
import java.io.ByteArrayOutputStream

object ShotPictures {
    const val RESTAURANT = "https://table.example.com/dongnae-kalguksu"

    /** 저녁 하늘 사진(1200×800). */
    val eveningSky: ByteArray by lazy {
        picture(1_200, 800, intArrayOf(0xFF27305E.toInt(), 0xFF8A4F7D.toInt(), 0xFFF08A5D.toInt(), 0xFFFFD08A.toInt()), floatArrayOf(0f, 0.45f, 0.72f, 1f)) {
            drawOval(800f, 455f, 920f, 575f, fill(0xFFFFEEC2))
            val hills = Path().apply {
                moveTo(0f, 620f)
                cubicTo(200f, 500f, 400f, 660f, 600f, 600f)
                cubicTo(800f, 540f, 1_000f, 640f, 1_200f, 570f)
                lineTo(1_200f, 800f)
                lineTo(0f, 800f)
                close()
            }
            drawPath(hills, fill(0xFF1F2544))
        }
    }

    /** 링크 카드에 붙는 식당 그림(1200×630). */
    private val restaurantCover: ByteArray by lazy {
        picture(1_200, 630, intArrayOf(0xFFE9D8B8.toInt(), 0xFFCBA672.toInt()), floatArrayOf(0f, 1f)) {
            drawOval(390f, 105f, 810f, 525f, fill(0xFFF8F3E8))
            drawOval(440f, 155f, 760f, 475f, fill(0xFFE3BE7E))
            val noodle = fill(0xFFF6E7C6).apply { style = Paint.Style.STROKE; strokeWidth = 11f }
            for (i in 0 until 7) {
                val y = 215f + i * 32f
                drawPath(Path().apply { moveTo(480f, y); cubicTo(560f, y - 26f, 640f, y + 26f, 720f, y) }, noodle)
            }
        }
    }

    /** 받아 둔 카드 하나가 든 미리보기. 네트워크를 쓰지 않는다 — 릴레이 주소를 모르면 앱은 새로 묻지 않는다. 카드의 글은 웹 촬영 도구가 넣는 것과 같다. */
    fun previews(): LinkPreviews {
        val made = LinkPreviews(relayUrl = { null }, accessToken = { null }, http = OkHttpTransport())
        val now = SystemClock.elapsedRealtime()
        val card = LinkPreview.Card(
            RESTAURANT, "table.example.com", "동네칼국수 — 바지락 칼국수와 손만두", "매일 11시부터 21시까지. 단체석은 하루 전에 예약해 주세요.", COVER_PATH,
        )
        made.inside<PreviewCache<LinkPreview.Card>>("cards").put(RESTAURANT, LinkPreview.Outcome.Hit(card), now)
        val cover = BitmapFactory.decodeByteArray(restaurantCover, 0, restaurantCover.size).asImageBitmap()
        made.inside<PreviewCache<ImageBitmap>>("images").put(COVER_PATH, LinkPreview.Outcome.Hit(cover), now)
        made.inside<MutableStateFlow<PreviewSites.Registry>>("_sites").value =
            PreviewSites.Registry(listOf(PreviewSites.Site("table", "식당", setOf("table.example.com"), preview = true)), fallback = false, open = true)
        return made
    }

    private const val COVER_PATH = "/v2/preview/image?u=shot"

    @Suppress("UNCHECKED_CAST")
    private fun <T> LinkPreviews.inside(name: String): T = LinkPreviews::class.java.getDeclaredField(name).apply { isAccessible = true }.get(this) as T

    private fun fill(color: Long) = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color.toInt() }

    /** 위에서 아래로 흐르는 바탕([colors]) 위에 그려 JPEG 로. */
    private fun picture(width: Int, height: Int, colors: IntArray, stops: FloatArray, draw: Canvas.() -> Unit): ByteArray {
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.drawColor(Color.BLACK)
        val ground = Paint().apply { shader = LinearGradient(0f, 0f, 0f, height.toFloat(), colors, stops, Shader.TileMode.CLAMP) }
        canvas.drawRect(0f, 0f, width.toFloat(), height.toFloat(), ground)
        canvas.draw()
        return ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it) }.toByteArray().also { bitmap.recycle() }
    }
}
