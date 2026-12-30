package com.smsync

import android.content.Context
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.MultiFormatReader
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.common.HybridBinarizer
import java.util.concurrent.Executors

/** Reads the Mac's setup code. Pictures are checked in memory and never saved or sent. */
class CodeScanner(private val context: Context, private val onCode: (String) -> Unit, private val onFailure: () -> Unit) {
    private val worker = Executors.newSingleThreadExecutor()
    private val reader = MultiFormatReader().apply {
        setHints(mapOf(DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE)))
    }
    private var provider: ProcessCameraProvider? = null
    private var stopped = false

    fun start(owner: LifecycleOwner, view: PreviewView) {
        val main = ContextCompat.getMainExecutor(context)
        val ready = ProcessCameraProvider.getInstance(context)
        ready.addListener({
            if (stopped) return@addListener
            try {
                val cameras = ready.get()
                provider = cameras
                val preview = Preview.Builder().build().also { it.setSurfaceProvider(view.surfaceProvider) }
                val analysis = ImageAnalysis.Builder()
                    .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).build()
                analysis.setAnalyzer(worker) { image ->
                    val code = image.use { read(it) }?.let(PairingOffer::fromQr) ?: return@setAnalyzer
                    main.execute { if (!stopped) { stop(); onCode(code) } }
                }
                val lens = listOf(CameraSelector.DEFAULT_BACK_CAMERA, CameraSelector.DEFAULT_FRONT_CAMERA)
                    .firstOrNull { cameras.hasCamera(it) } ?: throw IllegalStateException("No camera")
                cameras.unbindAll()
                cameras.bindToLifecycle(owner, lens, preview, analysis)
            } catch (error: Exception) {
                android.util.Log.w("CodeScanner", "Camera unavailable", error)
                if (!stopped) { stop(); onFailure() }
            }
        }, main)
    }

    private fun read(image: ImageProxy): String? {
        val plane = image.planes[0]
        // The last row may be shorter than the stride, so copy only what is there.
        val data = ByteArray(plane.rowStride * image.height)
        plane.buffer.rewind()
        plane.buffer.get(data, 0, minOf(plane.buffer.remaining(), data.size))
        return decode(data, plane.rowStride, image.width, image.height)
    }

    /** QR codes read at any rotation, so the image is not turned upright first. */
    internal fun decode(data: ByteArray, stride: Int, width: Int, height: Int): String? = try {
        val source = PlanarYUVLuminanceSource(data, stride, height, 0, 0, width, height, false)
        reader.decodeWithState(BinaryBitmap(HybridBinarizer(source))).text
    } catch (_: ReaderException) { null } finally { reader.reset() }

    fun stop() {
        if (stopped) return
        stopped = true
        provider?.unbindAll()
        worker.shutdown()
    }
}
