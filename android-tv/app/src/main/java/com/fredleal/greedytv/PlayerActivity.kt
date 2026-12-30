package com.fredleal.greedytv

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.widget.FrameLayout
import android.widget.TextView
import android.widget.Toast
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.PlayerView
import org.json.JSONArray

// 📘 PlayerActivity: o player em tela cheia (Media3/ExoPlayer, o mesmo usado por apps de streaming).
//    Toca HLS (.m3u8), MPEG-TS e MP4, não sofre bloqueio CORS e envia os cabeçalhos que o canal pede
//    (#EXTVLCOPT:http-referrer / http-user-agent / http-origin da lista).
//    Controle: OK mostra os controles · Voltar fecha · ▲/▼ ou CH+/CH− trocam de canal (só ao vivo).
@OptIn(UnstableApi::class)
class PlayerActivity : Activity() {
    private var player: ExoPlayer? = null
    private lateinit var playerView: PlayerView
    private var live = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val url = intent.getStringExtra(EXTRA_URL)
        if (url.isNullOrBlank()) { finish(); return }
        live = intent.getBooleanExtra(EXTRA_LIVE, false)

        playerView = PlayerView(this).apply {
            keepScreenOn = true
            setShowNextButton(false)
            setShowPreviousButton(false)
            setBackgroundColor(Color.BLACK)
        }
        val title = TextView(this).apply {
            text = intent.getStringExtra(EXTRA_TITLE) ?: ""
            setTextColor(Color.WHITE)
            textSize = 22f
            setShadowLayer(8f, 0f, 2f, Color.BLACK)
            setPadding(48, 32, 48, 32)
        }
        val root = FrameLayout(this)
        root.addView(playerView, FrameLayout.LayoutParams(-1, -1))
        root.addView(title, FrameLayout.LayoutParams(-2, -2, Gravity.TOP or Gravity.START))
        setContentView(root)
        title.postDelayed({ title.visibility = View.GONE }, 4000)

        // 📘 cabeçalhos pedidos pelo canal (linhas #EXTVLCOPT guardadas pela página em c.opts)
        var userAgent = "Mozilla/5.0 (Linux; Android) GreedyTV/1.0"
        val headers = HashMap<String, String>()
        val opts = try { JSONArray(intent.getStringExtra(EXTRA_OPTS) ?: "[]") } catch (e: Exception) { JSONArray() }
        val rx = Regex("http-(user-agent|referrer|referer|origin)=(.+)", RegexOption.IGNORE_CASE)
        for (i in 0 until opts.length()) {
            val m = rx.find(opts.optString(i)) ?: continue
            val value = m.groupValues[2].trim().trim('"')
            when (m.groupValues[1].lowercase()) {
                "user-agent" -> userAgent = value
                "origin" -> headers["Origin"] = value
                else -> headers["Referer"] = value
            }
        }
        val http = DefaultHttpDataSource.Factory()
            .setUserAgent(userAgent)
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(15000)
            .setReadTimeoutMs(15000)
            .setDefaultRequestProperties(headers)

        val exo = ExoPlayer.Builder(this)
            .setMediaSourceFactory(DefaultMediaSourceFactory(this).setDataSourceFactory(http))
            .build()
        player = exo
        playerView.player = exo

        val item = MediaItem.Builder().setUri(url)
        if (url.contains("m3u8", ignoreCase = true)) item.setMimeType(MimeTypes.APPLICATION_M3U8)
        exo.setMediaItem(item.build())
        exo.addListener(object : Player.Listener {
            override fun onPlayerError(error: PlaybackException) {
                val why = when (error.errorCode) {
                    PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS -> "o servidor recusou (bloqueio geográfico ou link fora do ar)"
                    PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
                    PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT -> "o servidor não respondeu"
                    PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED,
                    PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED -> "formato não suportado nesta TV"
                    else -> error.errorCodeName
                }
                Toast.makeText(this@PlayerActivity, "Não foi possível reproduzir: $why", Toast.LENGTH_LONG).show()
                finish()
            }
        })
        // 📘 v2: "continuar assistindo" — a página manda de onde retomar (ms); ao fechar, devolvemos a posição.
        val start = intent.getLongExtra(EXTRA_START, 0L)
        if (!live && start > 0) exo.seekTo(start)
        exo.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) {
                if (state == Player.STATE_ENDED && !live) finish()   // terminou: volta (e a página abre o próximo episódio)
            }
        })
        exo.prepare()
        exo.playWhenReady = true
    }

    // 📘 v2: antes de fechar, conta para a página onde o vídeo parou (só filmes/episódios; canal ao vivo não tem posição).
    override fun finish() {
        val p = player
        if (!live && p != null) {
            val dur = if (p.duration == C.TIME_UNSET) -1L else p.duration
            val pos = if (p.playbackState == Player.STATE_ENDED && dur > 0) dur else p.currentPosition
            if (pos > 0) setResult(RESULT_OK, Intent().putExtra(EXTRA_POS, pos).putExtra(EXTRA_DUR, dur))
        }
        super.finish()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.action == KeyEvent.ACTION_DOWN && live && !playerView.isControllerFullyVisible) {
            when (event.keyCode) {
                KeyEvent.KEYCODE_CHANNEL_UP, KeyEvent.KEYCODE_DPAD_UP -> { setResult(RESULT_PREV); finish(); return true }
                KeyEvent.KEYCODE_CHANNEL_DOWN, KeyEvent.KEYCODE_DPAD_DOWN -> { setResult(RESULT_NEXT); finish(); return true }
            }
        }
        return playerView.dispatchKeyEvent(event) || super.dispatchKeyEvent(event)
    }

    override fun onStop() {
        super.onStop()
        if (!isFinishing) finish()        // primeiro grava a posição (finish usa o player)…
        player?.release()                  // …depois libera o player
        player = null
    }

    companion object {
        const val EXTRA_URL = "url"
        const val EXTRA_TITLE = "title"
        const val EXTRA_OPTS = "opts"
        const val EXTRA_LIVE = "live"
        const val EXTRA_START = "start"
        const val EXTRA_POS = "pos"
        const val EXTRA_DUR = "dur"
        const val RESULT_NEXT = 101
        const val RESULT_PREV = 102
    }
}
