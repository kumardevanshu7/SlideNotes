package com.arigatolabs.slide_notes

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView

class CashfreeCheckoutActivity : Activity() {
    companion object {
        const val EXTRA_CHECKOUT_URL = "extra_checkout_url"
        private val UPI_SCHEMES = setOf(
            "upi", "tez", "gpay", "phonepe", "paytmmp", "paytm", "bhim", "cred", "amazonpay"
        )
    }

    private lateinit var webView: WebView
    private lateinit var progressBar: ProgressBar

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val checkoutUrl = intent.getStringExtra(EXTRA_CHECKOUT_URL)?.trim().orEmpty()
        if (checkoutUrl.isEmpty() || !checkoutUrl.startsWith("https://slidenotes.vercel.app/")) {
            setResult(RESULT_CANCELED)
            finish()
            return
        }

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.parseColor("#0C0D11"))
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        }

        val topBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(Color.parseColor("#14151C"))
            val padH = dp(12)
            val padV = dp(10)
            setPadding(padH, padV, padH, padV)
        }

        val closeBtn = ImageButton(this).apply {
            setImageResource(android.R.drawable.ic_menu_close_clear_cancel)
            setColorFilter(Color.WHITE)
            setBackgroundColor(Color.TRANSPARENT)
            contentDescription = "Close Checkout"
            setOnClickListener {
                setResult(RESULT_OK)
                finish()
            }
        }

        val titleView = TextView(this).apply {
            text = "Slide Notes • UPI Checkout"
            setTextColor(Color.WHITE)
            textSize = 15.5f
            setPadding(dp(8), 0, dp(8), 0)
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }

        topBar.addView(closeBtn)
        topBar.addView(titleView)

        progressBar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            isIndeterminate = false
            max = 100
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(3))
        }

        webView = WebView(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f
            )
            setBackgroundColor(Color.parseColor("#0C0D11"))
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.loadsImagesAutomatically = true
            settings.useWideViewPort = true
            settings.loadWithOverviewMode = true
            // Strip "; wv" from WebView UA so Cashfree enables UPI App Intent buttons on every Android device
            settings.userAgentString = settings.userAgentString
                .replace("; wv)", ")")
                .replace("; wv;", ";")
            webChromeClient = object : WebChromeClient() {
                override fun onProgressChanged(view: WebView?, newProgress: Int) {
                    progressBar.progress = newProgress
                    progressBar.visibility = if (newProgress >= 100) View.GONE else View.VISIBLE
                }
            }
            webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(
                    view: WebView?,
                    request: WebResourceRequest?
                ): Boolean {
                    val url = request?.url?.toString().orEmpty()
                    return handleUrl(url)
                }

                @Deprecated("Deprecated in Java")
                override fun shouldOverrideUrlLoading(view: WebView?, url: String?): Boolean {
                    return handleUrl(url.orEmpty())
                }
            }
        }

        root.addView(topBar)
        root.addView(progressBar)
        root.addView(webView)
        setContentView(root)

        webView.loadUrl(checkoutUrl)
    }

    private fun handleUrl(url: String): Boolean {
        if (url.isEmpty()) return false
        val uri = try {
            Uri.parse(url)
        } catch (_: Exception) {
            return false
        }
        val scheme = uri.scheme?.lowercase().orEmpty()

        // Close automatically when Cashfree completes and hits return_url
        if (uri.host == "slidenotes.vercel.app" &&
            uri.path?.startsWith("/api/cashfree-checkout") == true &&
            uri.getQueryParameter("returned") == "1"
        ) {
            setResult(RESULT_OK)
            finish()
            return true
        }

        if (scheme == "intent") {
            return try {
                val parsed = Intent.parseUri(url, Intent.URI_INTENT_SCHEME)
                parsed.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                try {
                    startActivity(parsed)
                    true
                } catch (_: Exception) {
                    val fallback = parsed.getStringExtra("browser_fallback_url")
                    if (!fallback.isNullOrEmpty() && fallback.startsWith("https://")) {
                        webView.loadUrl(fallback)
                        true
                    } else {
                        false
                    }
                }
            } catch (_: Exception) {
                false
            }
        }

        if (scheme in UPI_SCHEMES) {
            return try {
                val upiIntent = Intent(Intent.ACTION_VIEW, uri).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(upiIntent)
                true
            } catch (_: Exception) {
                false
            }
        }

        return false
    }

    override fun onBackPressed() {
        if (::webView.isInitialized && webView.canGoBack()) {
            webView.goBack()
        } else {
            setResult(RESULT_OK)
            super.onBackPressed()
        }
    }

    override fun onDestroy() {
        if (::webView.isInitialized) {
            webView.destroy()
        }
        super.onDestroy()
    }

    private fun dp(value: Int): Int {
        return (value * resources.displayMetrics.density).toInt()
    }
}
