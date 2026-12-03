package com.github.wgh136.venera

import android.Manifest
import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Proxy
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.Settings
import android.provider.DocumentsContract
import android.util.Log
import android.view.KeyEvent
import androidx.activity.result.ActivityResultCallback
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContract
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.documentfile.provider.DocumentFile
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import dev.flutter.packages.file_selector_android.FileUtils
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.GeneratedPluginRegistrant
import java.io.File
import java.io.FileOutputStream
import java.net.InetSocketAddress
import java.net.ProxySelector
import java.net.URI
import java.util.concurrent.atomic.AtomicInteger

class MainActivity : FlutterFragmentActivity() {
    private val volumeListen = VolumeListen()
    private var listening = false

    private val storageRequestCode = 0x10
    private val storagePermissionRequests = mutableListOf<(Boolean) -> Unit>()
    private var storagePermissionRequestPending = false

    private val nextLocalRequestCode = AtomicInteger()

    private val sharedTexts = ArrayList<String>()
    private val maxQueuedSharedTexts = 32

    private var textShareHandler: ((String) -> Unit)? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        if (intent?.action == Intent.ACTION_SEND) {
            if (intent.type == "text/plain") {
                val text = intent.getStringExtra(Intent.EXTRA_TEXT)
                if (text != null)
                    handleSharedText(text)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.action == Intent.ACTION_SEND) {
            if (intent.type == "text/plain") {
                val text = intent.getStringExtra(Intent.EXTRA_TEXT)
                if (text != null)
                    handleSharedText(text)
            }
        }
    }

    private fun handleSharedText(text: String) {
        if (textShareHandler != null) {
            textShareHandler?.invoke(text)
        } else {
            if (sharedTexts.size >= maxQueuedSharedTexts) {
                sharedTexts.removeAt(0)
            }
            sharedTexts.add(text)
        }
    }

    private fun <I, O> startContractForResult(
        contract: ActivityResultContract<I, O>,
        input: I,
        callback: ActivityResultCallback<O>
    ) {
        val key = "activity_rq_for_result#${nextLocalRequestCode.getAndIncrement()}"
        val registry = activityResultRegistry
        var launcher: ActivityResultLauncher<I>? = null
        val observer = object : LifecycleEventObserver {
            override fun onStateChanged(source: LifecycleOwner, event: Lifecycle.Event) {
                if (Lifecycle.Event.ON_DESTROY == event) {
                    launcher?.unregister()
                    lifecycle.removeObserver(this)
                }
            }
        }
        lifecycle.addObserver(observer)
        val newCallback = ActivityResultCallback<O> {
            launcher?.unregister()
            lifecycle.removeObserver(observer)
            callback.onActivityResult(it)
        }
        try {
            val registeredLauncher = registry.register(key, contract, newCallback)
            launcher = registeredLauncher
            registeredLauncher.launch(input)
        } catch (error: Exception) {
            launcher?.unregister()
            lifecycle.removeObserver(observer)
            throw error
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        GeneratedPluginRegistrant.registerWith(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "venera/method_channel"
        ).setMethodCallHandler { call, res ->
            when (call.method) {
                "getProxy" -> res.success(getProxy())
                "setScreenOn" -> {
                    val set = call.argument<Boolean>("set") ?: false
                    if (set) {
                        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    res.success(null)
                }

                "getDirectoryPath" -> {
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                    intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                    startContractForResult(ActivityResultContracts.StartActivityForResult(), intent) { activityResult ->
                        if (activityResult.resultCode != Activity.RESULT_OK) {
                            res.success(null)
                            return@startContractForResult
                        }
                        val pickedDirectoryUri = activityResult.data?.data
                        if (pickedDirectoryUri == null)
                            res.success(null)
                        else
                            onPickedDirectory(pickedDirectoryUri, res)
                    }
                }

                else -> res.notImplemented()
            }
        }

        val channel = EventChannel(flutterEngine.dartExecutor.binaryMessenger, "venera/volume")
        channel.setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    listening = true
                    volumeListen.onUp = {
                        events.success(1)
                    }
                    volumeListen.onDown = {
                        events.success(2)
                    }
                }

                override fun onCancel(arguments: Any?) {
                    listening = false
                }
            })

        val storageChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "venera/storage")
        storageChannel.setMethodCallHandler { _, res ->
            requestStoragePermission { result ->
                res.success(result)
            }
        }

        val selectFileChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "venera/select_file")
        selectFileChannel.setMethodCallHandler { req, res ->
            val mimeType = req.arguments as? String
            if (req.method != "selectFile" || mimeType.isNullOrBlank()) {
                res.error("INVALID_ARGUMENTS", "A MIME type is required", null)
            } else {
                openFile(res, mimeType)
            }
        }

        val shareTextChannel = EventChannel(flutterEngine.dartExecutor.binaryMessenger, "venera/text_share")
        shareTextChannel.setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    textShareHandler = {text ->
                        events.success(text)
                    }
                    if (sharedTexts.isNotEmpty()) {
                        for (text in sharedTexts) {
                            events.success(text)
                        }
                        sharedTexts.clear()
                    }
                }

                override fun onCancel(arguments: Any?) {
                    textShareHandler = null
                }
            })
    }

    private fun getProxy(): String {
        val address = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val proxyInfo = getSystemService(ConnectivityManager::class.java)?.defaultProxy
                ?: return "No Proxy"
            val proxyHost = proxyInfo.host
            if (proxyInfo.pacFileUrl != Uri.EMPTY || proxyHost.isNullOrBlank() || proxyInfo.port !in 1..65535) {
                return "No Proxy"
            }
            InetSocketAddress.createUnresolved(proxyHost, proxyInfo.port)
        } else {
            val selectedProxy = runCatching {
                ProxySelector.getDefault()?.select(URI("https://example.com"))
                    ?.firstOrNull { it.type() != Proxy.Type.DIRECT }
            }.getOrNull() ?: return "No Proxy"
            selectedProxy.address() as? InetSocketAddress ?: return "No Proxy"
        }
        val host = address.hostString.let {
            if (it.contains(":") && !it.startsWith("[")) "[$it]" else it
        }
        return "$host:${address.port}"
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (listening) {
            when (keyCode) {
                KeyEvent.KEYCODE_VOLUME_DOWN -> {
                    volumeListen.down()
                    return true
                }

                KeyEvent.KEYCODE_VOLUME_UP -> {
                    volumeListen.up()
                    return true
                }
            }
        }
        return super.onKeyDown(keyCode, event)
    }

    /// Ensure that the directory is accessible by dart:io
    private fun onPickedDirectory(uri: Uri, result: MethodChannel.Result) {
        if (hasStoragePermission()) {
            val documentId = runCatching {
                DocumentsContract.getTreeDocumentId(uri)
            }.getOrNull()
            val volume = documentId?.substringBefore(':')
            if (volume.equals("primary", ignoreCase = true)) {
                val storageRoot = Environment.getExternalStorageDirectory().canonicalFile
                val relativePath = documentId!!.substringAfter(':', "")
                val selectedDirectory = File(storageRoot, relativePath).canonicalFile
                if (selectedDirectory.path == storageRoot.path ||
                    selectedDirectory.path.startsWith(storageRoot.path + File.separator)
                ) {
                    result.success(selectedDirectory.absolutePath)
                    return
                }
            }
        }
        val selectedDirectory = runCatching {
            File.createTempFile("venera-selected-", "", cacheDir).also {
                if (!it.delete() || !it.mkdirs()) {
                    throw IllegalStateException("Could not create a temporary directory")
                }
            }
        }.getOrElse {
            result.error("CACHE_ERROR", it.message, null)
            return
        }
        val resolver = contentResolver
        Thread({
            try {
                val source = DocumentFile.fromTreeUri(this, uri)
                    ?: throw IllegalArgumentException("Could not open the selected directory")
                copyDirectory(resolver, source, selectedDirectory)
                runOnUiThread { result.success(selectedDirectory.absolutePath) }
            }
            catch (e: Exception) {
                selectedDirectory.deleteRecursively()
                runOnUiThread { result.error("COPY_ERROR", e.message, null) }
            }
        }, "venera-directory-copy").start()

    }

    private fun copyDirectory(resolver: ContentResolver, src: DocumentFile, destDir: File) {
        for (file in src.listFiles()) {
            val name = file.name
                ?: throw IllegalArgumentException("A selected item has no file name")
            if (name == "." || name == ".." || name.contains(File.separator)) {
                throw IllegalArgumentException("A selected item has an invalid file name")
            }
            if (file.isDirectory) {
                val newDir = File(destDir, name)
                if (!newDir.mkdir() && !newDir.isDirectory) {
                    throw IllegalStateException("Could not create directory: $name")
                }
                copyDirectory(resolver, file, newDir)
            } else {
                val newFile = File(destDir, name)
                val input = resolver.openInputStream(file.uri)
                    ?: throw IllegalStateException("Could not read file: $name")
                input.use {
                    FileOutputStream(newFile).use { output ->
                        it.copyTo(output, bufferSize = DEFAULT_BUFFER_SIZE)
                    }
                }
            }
        }
    }

    private fun hasStoragePermission(): Boolean {
        return if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.READ_EXTERNAL_STORAGE
            ) == PackageManager.PERMISSION_GRANTED && ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.WRITE_EXTERNAL_STORAGE
            ) == PackageManager.PERMISSION_GRANTED
        } else {
            Environment.isExternalStorageManager()
        }
    }

    private fun requestStoragePermission(result: (Boolean) -> Unit) {
        if (hasStoragePermission()) {
            result(true)
            return
        }
        storagePermissionRequests.add(result)
        if (storagePermissionRequestPending) return
        storagePermissionRequestPending = true

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            try {
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(
                        Manifest.permission.READ_EXTERNAL_STORAGE,
                        Manifest.permission.WRITE_EXTERNAL_STORAGE
                    ),
                    storageRequestCode
                )
            } catch (_: Exception) {
                finishStoragePermissionRequest(false)
            }
        } else {
            try {
                val intent = Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION)
                intent.addCategory("android.intent.category.DEFAULT")
                intent.data = Uri.parse("package:$packageName")
                startContractForResult(ActivityResultContracts.StartActivityForResult(), intent) { _ ->
                    finishStoragePermissionRequest(Environment.isExternalStorageManager())
                }
            } catch (_: Exception) {
                finishStoragePermissionRequest(false)
            }
        }
    }

    private fun finishStoragePermissionRequest(granted: Boolean) {
        storagePermissionRequestPending = false
        val callbacks = storagePermissionRequests.toList()
        storagePermissionRequests.clear()
        callbacks.forEach { it(granted) }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == storageRequestCode) {
            finishStoragePermissionRequest(grantResults.isNotEmpty() && grantResults.all {
                it == PackageManager.PERMISSION_GRANTED
            })
        }
    }

    private fun openFile(result: MethodChannel.Result, mimeType: String) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
        intent.addCategory(Intent.CATEGORY_OPENABLE)
        intent.type = mimeType
        startContractForResult(ActivityResultContracts.StartActivityForResult(), intent){ activityResult ->
            if (activityResult.resultCode != Activity.RESULT_OK) {
                result.success(null)
                return@startContractForResult
            }
            val uri = activityResult.data?.data
            if (uri == null) {
                result.success(null)
                return@startContractForResult
            }
            val contentResolver = contentResolver
            val file = DocumentFile.fromSingleUri(this, uri)
            if (file == null) {
                result.success(null)
                return@startContractForResult
            }
            val fileName = file.name
            if (fileName == null) {
                result.success(null)
                return@startContractForResult
            }
            if(hasStoragePermission()) {
                try {
                    val filePath = FileUtils.getPathFromUri(this, uri)
                    result.success(filePath)
                    return@startContractForResult
                }
                catch (e: Exception) {
                    // ignore
                }
            }
            // use copy method
            val tmp = try {
                File.createTempFile("venera-", "-$fileName", cacheDir)
            } catch (e: Exception) {
                result.error("CACHE_ERROR", e.message, null)
                return@startContractForResult
            }
            Log.i("Venera", "copy file ($fileName) to ${tmp.absolutePath}")
            Thread({
                try {
                    val input = contentResolver.openInputStream(uri)
                        ?: throw IllegalStateException("Could not read selected file")
                    input.use {
                        FileOutputStream(tmp).use { output ->
                            it.copyTo(output, bufferSize = DEFAULT_BUFFER_SIZE)
                            output.flush()
                        }
                    }
                    runOnUiThread { result.success(tmp.absolutePath) }
                }
                catch (e: Exception) {
                    tmp.delete()
                    runOnUiThread { result.error("COPY_ERROR", e.message, null) }
                }
            }, "venera-file-copy").start()
        }
    }
}

class VolumeListen {
    var onUp = fun() {}
    var onDown = fun() {}
    fun up() {
        onUp()
    }

    fun down() {
        onDown()
    }
}

