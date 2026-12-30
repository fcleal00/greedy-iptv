package com.fredleal.greedytv

import android.annotation.SuppressLint
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.view.KeyEvent
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Toast
import androidx.webkit.WebViewAssetLoader

// 📘 MainActivity: a tela principal. Abre o app web (assets/index.html = Greedy-IPTV.html) num WebView,
//    o "navegador embutido" do Android. A página detecta window.GreedyTV e entra no modo TV:
//    setas do controle movem o foco, OK abre, e o vídeo é entregue ao PlayerActivity (player nativo).
//    O endereço https://appassets.androidplatform.net é falso de propósito: o WebViewAssetLoader responde
//    com os arquivos de dentro do APK, e a página roda como "site https" (guarda favoritos e configurações).
@Suppress("DEPRECATION")
class MainActivity : Activity() {
    private lateinit var web: WebView
    private val assetLoader by lazy {
        WebViewAssetLoader.Builder()
            .addPathHandler("/assets/", WebViewAssetLoader.AssetsPathHandler(this))
            .build()
    }

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        web = WebView(this)
        setContentView(web)
        web.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true                                   // favoritos, listas e chave do TMDB
            mediaPlaybackRequiresUserGesture = false
            mixedContentMode = WebSettings.MIXED_CONTENT_ALWAYS_ALLOW   // listas com link http
            useWideViewPort = true                                     // respeita a largura de 1280 do modo TV
            loadWithOverviewMode = true
        }
        web.addJavascriptInterface(Bridge(), "GreedyTV")
        web.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? =
                assetLoader.shouldInterceptRequest(request.url)
        }
        web.isFocusable = true
        web.isFocusableInTouchMode = true
        if (savedInstanceState != null) web.restoreState(savedInstanceState)
        else web.loadUrl("https://appassets.androidplatform.net/assets/index.html")
        web.requestFocus()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        web.saveState(outState)
    }

    // 📘 Bridge: o que a página pode chamar.
    //    GreedyTV.play(link, título, cabeçalhos, aoVivo) abre o player nativo.
    //    GreedyTV.openUrl(link) abre o link no app certo da TV (ex.: trailer no app YouTube).
    inner class Bridge {
        @JavascriptInterface
        fun openUrl(url: String) {
            runOnUiThread {
                try {
                    startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                } catch (e: ActivityNotFoundException) {
                    Toast.makeText(this@MainActivity, "Instale o app YouTube na TV para ver o trailer.", Toast.LENGTH_LONG).show()
                }
            }
        }

        @JavascriptInterface
        fun play(url: String, title: String, opts: String, live: Boolean) = playAt(url, title, opts, live, 0.0)

        // 📘 v2: playAt(..., início em ms) — usado pelo "Continuar assistindo".
        //    (números chegam do JavaScript como Double; convertemos para Long)
        @JavascriptInterface
        fun playAt(url: String, title: String, opts: String, live: Boolean, startMs: Double) {
            runOnUiThread {
                val i = Intent(this@MainActivity, PlayerActivity::class.java)
                    .putExtra(PlayerActivity.EXTRA_URL, url)
                    .putExtra(PlayerActivity.EXTRA_TITLE, title)
                    .putExtra(PlayerActivity.EXTRA_OPTS, opts)
                    .putExtra(PlayerActivity.EXTRA_LIVE, live)
                    .putExtra(PlayerActivity.EXTRA_START, startMs.toLong())
                startActivityForResult(i, REQ_PLAY)
            }
        }
    }

    // 📘 Quando o player fecha com ▲/▼ (ou CH+/CH−) num canal ao vivo, pede à página o canal anterior/seguinte.
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQ_PLAY) return
        when (resultCode) {
            PlayerActivity.RESULT_NEXT -> web.evaluateJavascript("step(1)", null)
            PlayerActivity.RESULT_PREV -> web.evaluateJavascript("step(-1)", null)
            RESULT_OK -> if (data != null) {                       // v2: posição do filme/episódio para "Continuar assistindo"
                val pos = data.getLongExtra(PlayerActivity.EXTRA_POS, 0L)
                val dur = data.getLongExtra(PlayerActivity.EXTRA_DUR, -1L)
                web.evaluateJavascript("window.tvProgress&&tvProgress($pos,$dur)", null)
            }
        }
    }

    // 📘 Botão Voltar: a página fecha o que estiver aberto (tvBack). Na tela inicial ela responde "não", e o app sai.
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.keyCode == KeyEvent.KEYCODE_BACK) {
            if (event.action == KeyEvent.ACTION_UP) {
                web.evaluateJavascript("(window.tvBack&&window.tvBack())?1:0") { r -> if (r != "1") finish() }
            }
            return true
        }
        return super.dispatchKeyEvent(event)
    }

    override fun onDestroy() {
        web.destroy()
        super.onDestroy()
    }

    companion object { const val REQ_PLAY = 7 }
}
