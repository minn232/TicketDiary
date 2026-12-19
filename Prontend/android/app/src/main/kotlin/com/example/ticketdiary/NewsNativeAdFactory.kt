package com.example.ticketdiary

import android.content.Context
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.widget.ImageView
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import com.google.android.gms.ads.nativead.MediaView
import com.google.android.gms.ads.nativead.NativeAd
import com.google.android.gms.ads.nativead.NativeAdView
import io.flutter.plugins.googlemobileads.NativeAdFactory

class NewsNativeAdFactory(private val context: Context) : NativeAdFactory {
    private fun dp(value: Int) = (value * context.resources.displayMetrics.density).toInt()
    private val ink = Color.rgb(75, 61, 31)
    private fun label(size: Float) = TextView(context).apply {
        textSize = size
        setTextColor(ink)
        includeFontPadding = false
        gravity = Gravity.CENTER_VERTICAL
    }
    override fun createNativeAd(nativeAd: NativeAd, customOptions: MutableMap<String, Any>?): NativeAdView {
        val card = NativeAdView(context)
        card.setBackgroundColor(Color.rgb(255, 243, 196))
        val stack = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(1), dp(7), dp(1), dp(7))
        }
        card.addView(stack, FrameLayout.LayoutParams(-1, -1))
        val header = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL }
        val badge = label(10f).apply {
            text = "광고"
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                cornerRadius = dp(3).toFloat()
                setStroke(dp(1), Color.rgb(184, 161, 102))
            }
        }
        header.addView(badge, LinearLayout.LayoutParams(dp(28), dp(18)))
        val advertiser = label(10f).apply {
            text = nativeAd.advertiser
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
            setPadding(dp(4), 0, 0, 0)
        }
        header.addView(advertiser, LinearLayout.LayoutParams(0, dp(18), 1f))
        card.advertiserView = advertiser
        // Reserve the SDK's top-right AdChoices overlay.
        header.addView(View(context), LinearLayout.LayoutParams(dp(24), dp(18)))
        stack.addView(header, LinearLayout.LayoutParams(-1, dp(18)))
        val row = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        val icon = ImageView(context).apply {
            setImageDrawable(nativeAd.icon?.drawable)
            scaleType = ImageView.ScaleType.FIT_CENTER
            visibility = if (nativeAd.icon == null) View.GONE else View.VISIBLE
        }
        row.addView(icon, LinearLayout.LayoutParams(dp(26), dp(26)).apply { marginEnd = dp(5) })
        card.iconView = icon
        val title = label(12f).apply {
            text = nativeAd.headline
            maxLines = 2
            ellipsize = android.text.TextUtils.TruncateAt.END
            setTypeface(typeface, android.graphics.Typeface.BOLD)
        }
        row.addView(title, LinearLayout.LayoutParams(0, -1, 1f))
        card.headlineView = title
        stack.addView(row, LinearLayout.LayoutParams(-1, dp(32)).apply { topMargin = dp(4) })
        val media = MediaView(context).apply {
            mediaContent = nativeAd.mediaContent
            minimumHeight = dp(120)
            setImageScaleType(ImageView.ScaleType.FIT_CENTER)
        }
        stack.addView(media, LinearLayout.LayoutParams(-1, 0, 1f).apply { topMargin = dp(4) })
        card.mediaView = media
        val cta = label(12f).apply {
            text = nativeAd.callToAction
            gravity = Gravity.CENTER
            visibility = if (nativeAd.callToAction == null) View.GONE else View.VISIBLE
            background = GradientDrawable().apply {
                setColor(Color.rgb(242, 215, 126)); cornerRadius = dp(4).toFloat()
            }
        }
        stack.addView(cta, LinearLayout.LayoutParams(-1, dp(28)).apply { topMargin = dp(4) })
        card.callToActionView = cta
        card.setNativeAd(nativeAd)
        return card
    }
}
