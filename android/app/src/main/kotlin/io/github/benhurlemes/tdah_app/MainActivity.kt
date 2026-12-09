package io.github.benhurlemes.tdah_app

import android.app.NotificationManager
import android.app.PictureInPictureParams
import android.content.ContentValues
import android.content.Intent
import android.content.res.Configuration
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import android.util.Rational
import android.view.WindowManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    /** Canal da janela flutuante (picture-in-picture) e do alarme. */
    private var janela: MethodChannel? = null

    /** Prévia de um toque da galeria (Ajustes > Toques > Ouvir). */
    private var previa: MediaPlayer? = null

    /** Entrar sozinho na janelinha ao sair do app (pomodoro contando). */
    private var pipAutomatico = false

    /** Cronômetro fixado por cima dos outros apps (toque passa através). */
    private val fixada by lazy {
        FixedTimerOverlay(applicationContext) {
            atualizarPipAutomatico()
            janela?.invokeMethod("desfixou", null)
            // Desfixar volta para o app.
            startActivity(
                Intent(this, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or Intent.FLAG_ACTIVITY_NEW_TASK)
            )
        }
    }

    private fun atualizarPipAutomatico() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            setPictureInPictureParams(pipParams()!!)
        }
    }

    /** Liga ou desliga o cronômetro fixado. Devolve true, false ou "permissao". */
    private fun fixar(args: Map<*, *>?): Any {
        if (args?.get("ligar") != true) {
            fixada.esconder()
            atualizarPipAutomatico()
            return true
        }
        if (!fixada.podeMostrar()) {
            // Abre o ajuste "Sobrepor a outros apps" do TDAH.
            try {
                startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                        Uri.parse("package:$packageName")
                    )
                )
            } catch (_: Exception) {
            }
            return "permissao"
        }
        val ok = fixada.mostrar(
            (args["cor"] as? Number)?.toInt() ?: 0xFF0D1320.toInt(),
            (args["corTexto"] as? Number)?.toInt() ?: 0xFFE6ECF4.toInt(),
            args["rotulo"] as? String ?: "",
            args["relogio"] as? String ?: "",
        )
        if (!ok) return false
        // Fixado já fica por cima: sem picture-in-picture ao sair, e o app
        // vai para trás para mostrar o que estava aberto antes.
        atualizarPipAutomatico()
        moveTaskToBack(true)
        return true
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        verAlarme(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        verAlarme(intent)
    }

    /**
     * Aberto pelo alarme do pomodoro (tela cheia): aparece por cima da tela
     * de bloqueio e acende a tela, como um despertador. Só nesse caso: nas
     * outras vezes o app continua pedindo o desbloqueio (o diário é pessoal).
     */
    private fun verAlarme(intent: Intent?) {
        if (intent?.action == "SELECT_NOTIFICATION" &&
            intent.getStringExtra("payload") == "alarme"
        ) {
            alarmeNaTelaBloqueada(true)
        }
    }

    private fun alarmeNaTelaBloqueada(ligado: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(ligado)
            setTurnScreenOn(ligado)
        } else {
            @Suppress("DEPRECATION")
            val flags = WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            if (ligado) window.addFlags(flags) else window.clearFlags(flags)
        }
    }

    private fun pipParams(): PictureInPictureParams? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return null
        val b = PictureInPictureParams.Builder().setAspectRatio(Rational(16, 10))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            b.setAutoEnterEnabled(pipAutomatico && !fixada.aberta)
            b.setSeamlessResizeEnabled(false)
        }
        return b.build()
    }

    private fun entrarPip(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        if (!packageManager.hasSystemFeature("android.software.picture_in_picture")) {
            return false
        }
        return try {
            enterPictureInPictureMode(pipParams()!!)
        } catch (e: IllegalStateException) {
            // O usuário desligou o picture-in-picture do app nos ajustes.
            false
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        // Android 12+ entra sozinho (setAutoEnterEnabled); antes, entra aqui.
        if (pipAutomatico && !fixada.aberta && Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            entrarPip()
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        janela?.invokeMethod("pipMudou", isInPictureInPictureMode)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        janela = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tdah/janela").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "entrarPip" -> result.success(entrarPip())
                    "sairPip" -> {
                        // Abre o app inteiro de novo (sai da janelinha).
                        startActivity(
                            Intent(this, MainActivity::class.java)
                                .addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                        )
                        result.success(null)
                    }
                    "fixar" -> result.success(fixar(call.arguments as? Map<*, *>))
                    "atualizarFixada" -> {
                        fixada.atualizar(
                            call.argument<String>("rotulo") ?: "",
                            call.argument<String>("relogio") ?: "",
                        )
                        result.success(null)
                    }
                    "pipAutomatico" -> {
                        pipAutomatico = call.arguments == true
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            setPictureInPictureParams(pipParams()!!)
                        }
                        result.success(null)
                    }
                    "alarmeNaTelaBloqueada" -> {
                        alarmeNaTelaBloqueada(call.arguments == true)
                        result.success(null)
                    }
                    "podeTelaCheia" -> {
                        if (Build.VERSION.SDK_INT >= 34) {
                            val nm = getSystemService(NotificationManager::class.java)
                            result.success(nm.canUseFullScreenIntent())
                        } else {
                            result.success(true)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
        // Galeria de toques: prévia (volume de mídia) e sons trazidos pelo
        // usuário, copiados para a pasta de sons do aparelho para os avisos.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tdah/som")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "ouvirToque" -> {
                        pararPrevia()
                        previa = try {
                            criarPrevia(
                                call.argument<String>("raw"),
                                call.argument<String>("caminho"),
                                call.argument<Boolean>("sistema") == true,
                            )
                        } catch (e: Exception) {
                            null
                        }
                        previa?.setOnCompletionListener { pararPrevia() }
                        previa?.start()
                        result.success(previa != null)
                    }
                    "pararToque" -> {
                        pararPrevia()
                        result.success(null)
                    }
                    "registrarToque" -> try {
                        result.success(
                            registrarToque(
                                call.argument<String>("caminho")!!,
                                call.argument<String>("nome")!!,
                            )
                        )
                    } catch (e: Exception) {
                        result.error("toque", e.message, null)
                    }
                    "apagarToque" -> {
                        try {
                            contentResolver.delete(Uri.parse(call.argument<String>("uri")!!), null, null)
                        } catch (e: Exception) {
                            // já não estava lá (ou é de uma instalação antiga do app)
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // Atualização: abre o instalador do Android com o APK baixado do GitHub.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tdah/atualizacao")
            .setMethodCallHandler { call, result ->
                if (call.method == "abrirArquivo") {
                    abrirArquivo(call.argument<String>("caminho")!!, call.argument<String>("tipo")!!, result)
                    return@setMethodCallHandler
                }
                if (call.method != "instalarApk") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    val apk = File(call.argument<String>("caminho")!!)
                    val uri = FileProvider.getUriForFile(
                        this, "$packageName.atualizacao", apk
                    )
                    val intent = Intent(Intent.ACTION_VIEW)
                        .setDataAndType(uri, "application/vnd.android.package-archive")
                        .addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_ACTIVITY_NEW_TASK
                        )
                    startActivity(intent)
                    result.success(null)
                } catch (e: Exception) {
                    result.error("instalar", e.message, null)
                }
            }
    }

    private fun criarPrevia(raw: String?, caminho: String?, sistema: Boolean): MediaPlayer? {
        if (raw != null) {
            val id = resources.getIdentifier(raw, "raw", packageName)
            return if (id == 0) null else MediaPlayer.create(this, id)
        }
        val uri = when {
            caminho != null -> Uri.fromFile(File(caminho))
            sistema -> RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            else -> null
        } ?: return null
        return MediaPlayer().apply {
            setAudioAttributes(
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).build()
            )
            setDataSource(this@MainActivity, uri)
            prepare()
        }
    }

    /**
     * Os avisos do Android só tocam sons que o sistema consegue ler. A partir
     * do Android 10 o toque vai para Notifications/TDAH (MediaStore, sem pedir
     * permissão); antes disso, o sistema ganha leitura do arquivo do app.
     */
    private fun registrarToque(caminho: String, nome: String): String {
        val origem = File(caminho)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val mime = when (origem.extension.lowercase()) {
                "mp3" -> "audio/mpeg"
                "wav" -> "audio/x-wav"
                "ogg" -> "audio/ogg"
                "m4a" -> "audio/mp4"
                "flac" -> "audio/flac"
                else -> "audio/*"
            }
            val valores = ContentValues().apply {
                put(MediaStore.Audio.Media.DISPLAY_NAME, origem.name)
                put(MediaStore.Audio.Media.TITLE, nome)
                put(MediaStore.Audio.Media.MIME_TYPE, mime)
                put(
                    MediaStore.Audio.Media.RELATIVE_PATH,
                    Environment.DIRECTORY_NOTIFICATIONS + "/TDAH"
                )
                put(MediaStore.Audio.Media.IS_NOTIFICATION, 1)
                put(MediaStore.Audio.Media.IS_ALARM, 1)
                put(MediaStore.Audio.Media.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, valores
            ) ?: throw IllegalStateException("sem lugar para o som")
            contentResolver.openOutputStream(uri)!!.use { saida ->
                origem.inputStream().use { it.copyTo(saida) }
            }
            valores.clear()
            valores.put(MediaStore.Audio.Media.IS_PENDING, 0)
            contentResolver.update(uri, valores, null, null)
            return uri.toString()
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.atualizacao", origem)
        grantUriPermission("com.android.systemui", uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        grantUriPermission("android", uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        return uri.toString()
    }

    private fun pararPrevia() {
        previa?.release()
        previa = null
    }

    override fun onDestroy() {
        pararPrevia()
        fixada.esconder()
        super.onDestroy()
    }

    /** Quadros: abre um anexo de cartão com o app que o Android escolher. */
    private fun abrirArquivo(caminho: String, tipo: String, result: MethodChannel.Result) {
        try {
            val uri = FileProvider.getUriForFile(this, "$packageName.atualizacao", File(caminho))
            val intent = Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, tipo)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(Intent.createChooser(intent, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            result.success(null)
        } catch (e: Exception) {
            result.error("abrir", e.message, null)
        }
    }
}
