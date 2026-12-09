package io.github.benhurlemes.tdah_app

import android.content.Context
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.provider.Settings
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView

/**
 * Cronômetro do pomodoro "fixado" por cima dos outros apps.
 *
 * O picture-in-picture do Android sempre pega os toques, então aqui são duas
 * janelinhas sobrepostas (permissão "Sobrepor a outros apps"):
 * - o relógio, meio transparente e que não recebe toques: o toque passa para
 *   o app de trás. O Android só deixa o toque passar se a janela tiver no
 *   máximo 80% de opacidade, por isso [OPACIDADE] fica abaixo disso;
 * - o botão de desfixar, pequeno, logo acima do relógio: é a única parte que
 *   recebe toques.
 */
class FixedTimerOverlay(
    private val context: Context,
    private val aoDesfixar: () -> Unit,
) {
    private val wm = context.getSystemService(WindowManager::class.java)
    private var relogio: LinearLayout? = null
    private var rotuloView: TextView? = null
    private var tempoView: TextView? = null
    private var botao: TextView? = null

    val aberta: Boolean get() = relogio != null

    fun podeMostrar(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(context)

    private fun dp(v: Int): Int = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), context.resources.displayMetrics
    ).toInt()

    private fun params(tocavel: Boolean, y: Int): WindowManager.LayoutParams {
        val tipo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }
        var flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
        if (!tocavel) flags = flags or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
        return WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            tipo,
            flags,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.END
            x = dp(12)
            this.y = y
        }
    }

    private fun fundo(cor: Int, raio: Int) = GradientDrawable().apply {
        setColor(cor)
        cornerRadius = dp(raio).toFloat()
    }

    /** Mostra (ou atualiza as cores). Devolve false se faltar a permissão. */
    fun mostrar(corFundo: Int, corTexto: Int, rotulo: String, tempo: String): Boolean {
        if (!podeMostrar()) return false
        if (relogio == null) {
            val r = TextView(context).apply {
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
                setTextColor(corTexto)
            }
            val t = TextView(context).apply {
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 34f)
                setTextColor(corTexto)
                typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
                fontFeatureSettings = "tnum"
            }
            val caixa = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER_HORIZONTAL
                setPadding(dp(16), dp(8), dp(16), dp(10))
                background = fundo(corFundo, 16)
                addView(r)
                addView(t)
            }
            val p = params(tocavel = false, y = dp(140))
            p.alpha = OPACIDADE
            val b = TextView(context).apply {
                text = "📌 Desfixar"
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
                setTextColor(corTexto)
                setPadding(dp(12), dp(8), dp(12), dp(8))
                background = fundo(corFundo, 20)
                contentDescription = "Desfixar o cronômetro"
                setOnClickListener {
                    esconder()
                    aoDesfixar()
                }
            }
            try {
                wm.addView(caixa, p)
                wm.addView(b, params(tocavel = true, y = dp(96)))
            } catch (e: Exception) {
                // Permissão tirada no meio do caminho ou ROM que recusa.
                tirar(caixa)
                tirar(b)
                return false
            }
            relogio = caixa
            rotuloView = r
            tempoView = t
            botao = b
        }
        atualizar(rotulo, tempo)
        return true
    }

    fun atualizar(rotulo: String, tempo: String) {
        rotuloView?.text = rotulo
        tempoView?.text = tempo
    }

    fun esconder() {
        tirar(relogio)
        tirar(botao)
        relogio = null
        rotuloView = null
        tempoView = null
        botao = null
    }

    private fun tirar(v: View?) {
        if (v == null) return
        try {
            wm.removeView(v)
        } catch (_: Exception) {
        }
    }

    companion object {
        /** Abaixo de 0.8: acima disso o Android não deixa o toque passar. */
        const val OPACIDADE = 0.6f
    }
}
