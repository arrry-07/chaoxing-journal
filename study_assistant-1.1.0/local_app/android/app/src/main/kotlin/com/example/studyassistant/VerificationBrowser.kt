package com.example.studyassistant

import android.app.Dialog
import android.graphics.Color
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import android.webkit.WebSettings
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import com.example.studyassistant.pigeon.FlutterError
import com.example.studyassistant.pigeon.VerificationCookieSeedDto
import com.example.studyassistant.pigeon.VerificationOriginCookiesDto
import com.example.studyassistant.pigeon.VerificationSessionResultDto
import java.io.ByteArrayInputStream

/** Transient first-party browser. No JS bridge, credential logging, or external navigation. */
class VerificationBrowser(private val activity: MainActivity) {
    private var closeAction: (() -> Unit)? = null
    private val closedCallbacks = mutableListOf<(Boolean) -> Unit>()
    fun close(onCleared: (Boolean) -> Unit = {}) {
        val action = closeAction
        if (action == null) WebSessionCleaner.clear(activity, onComplete = onCleared)
        else { closedCallbacks.add(onCleared); action() }
    }
    private fun trusted(url: String): Boolean = BrowserPolicy.isTrustedChaoxingUrl(url)
    fun open(
        url: String?,
        cookies: List<VerificationCookieSeedDto>,
        userAgent: String?,
        callback: (Result<VerificationSessionResultDto?>) -> Unit,
    ) {
        if (url == null || !trusted(url)) {
            callback(Result.failure(FlutterError("invalid_origin", "验证地址不可用", null)))
            return
        }
        val manager = CookieManager.getInstance()
        val dialog = Dialog(activity, android.R.style.Theme_Material_Light_NoActionBar)
        val layout = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(Color.rgb(247,245,236)) }
        val status = TextView(activity).apply { text = "学习通访问验证\n请在网页内完成验证，再点继续。登录信息仅用于学习通。"; textSize = 16f; setPadding(20,20,20,12) }
        val browser = WebView(activity)
        if (!userAgent.isNullOrBlank()) browser.settings.userAgentString = userAgent
        browser.settings.javaScriptEnabled = true
        browser.settings.domStorageEnabled = true
        browser.settings.allowFileAccess = false
        browser.settings.allowContentAccess = false
        browser.settings.mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
        manager.setAcceptCookie(true)
        manager.setAcceptThirdPartyCookies(browser, false)
        val origins = linkedSetOf(
            "https://chaoxing.com/",
            "https://mooc1.chaoxing.com/",
            "https://mooc1-api.chaoxing.com/",
            "https://mooc2-ans.chaoxing.com/",
            "https://mobilelearn.chaoxing.com/",
            "https://notice.chaoxing.com/",
            "https://i.chaoxing.com/",
        )
        BrowserPolicy.trustedChaoxingPageOrigin(url)?.let { origins.add(it) }
        cookies.map { it.url }.forEach { raw ->
            BrowserPolicy.trustedChaoxingOrigin(raw)?.let { origins.add(it) }
            BrowserPolicy.trustedChaoxingPageOrigin(raw)?.let { origins.add(it) }
        }
        browser.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val rawTarget = request.url.toString()
                val upgraded = BrowserPolicy.upgradeChaoxingNavigationUrl(
                    rawTarget,
                    request.isForMainFrame,
                    request.method,
                )
                if (upgraded != null) {
                    BrowserPolicy.trustedChaoxingOrigin(upgraded)?.let { origins.add(it) }
                    view.loadUrl(upgraded)
                    return true
                }
                if (trusted(rawTarget)) {
                    BrowserPolicy.trustedChaoxingOrigin(rawTarget)?.let { origins.add(it) }
                    return false
                }
                return true
            }
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
                return if (trusted(request.url.toString())) null else WebResourceResponse("text/plain", "utf-8", ByteArrayInputStream(ByteArray(0)))
            }
            override fun onPageFinished(view: WebView, loaded: String) {
                BrowserPolicy.trustedChaoxingOrigin(loaded)?.let { origins.add(it) }
                BrowserPolicy.trustedChaoxingPageOrigin(loaded)?.let { origins.add(it) }
            }
        }
        val actions = LinearLayout(activity)
        var finished = false
        fun finish(collect: Boolean) {
            if (finished) return
            finished = true
            closeAction = null
            if (collect) runCatching { manager.flush() }
            val exported = if (collect) {
                origins.mapNotNull { origin ->
                    manager.getCookie(origin)?.let { cookieHeader ->
                        VerificationOriginCookiesDto(url = origin, cookies = cookieHeader)
                    }
                }
            } else {
                emptyList()
            }
            val agent = browser.settings.userAgentString
            browser.stopLoading()
            layout.removeView(browser)
            dialog.dismiss()
            WebSessionCleaner.clear(activity, browser) { cleaned ->
                // Export only after ending the persistent WebView session.
                if (cleaned) {
                    callback(
                        Result.success(
                            if (collect) {
                                VerificationSessionResultDto(origins = exported, userAgent = agent)
                            } else {
                                null
                            },
                        ),
                    )
                } else {
                    callback(
                        Result.failure(
                            FlutterError("web_cleanup_failed", "验证网站数据清理失败，请重试", null),
                        ),
                    )
                }
                val callbacks = closedCallbacks.toList()
                closedCallbacks.clear()
                callbacks.forEach { it(cleaned) }
            }
        }
        closeAction = { finish(false) }
        dialog.setOnDismissListener { finish(false) }
        actions.addView(Button(activity).apply { text="返回"; setOnClickListener { finish(false) } }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT,1f))
        actions.addView(Button(activity).apply { text="刷新网页"; setOnClickListener { browser.reload() } }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT,1f))
        actions.addView(Button(activity).apply { text="继续同步"; setOnClickListener { finish(true) } }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT,1f))
        layout.addView(status)
        layout.addView(actions)
        layout.addView(browser, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,0,1f))
        dialog.setContentView(layout)
        dialog.setOnCancelListener { finish(false) }
        dialog.show()
        // Clear the shared app profile before seeding this transient session.
        // This initial cleanup must preserve the live View.
        WebSessionCleaner.clear(activity) { cleaned ->
            if (!cleaned) { finish(false); return@clear }
            fun seed(index: Int) {
                if (finished) return
                if (index == cookies.size) {
                    runCatching { manager.flush() }
                    browser.loadUrl(url)
                    return
                }
                val entry = cookies[index]
                val origin = entry.url
                val value = entry.value
                if (!trusted(origin)) seed(index + 1)
                else manager.setCookie(origin, value) { seed(index + 1) }
            }
            seed(0)
        }
    }
}
