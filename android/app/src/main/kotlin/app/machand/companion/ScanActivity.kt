package app.machand.companion

import android.view.View
import com.journeyapps.barcodescanner.CaptureActivity
import com.journeyapps.barcodescanner.DecoratedBarcodeView

/** The scanner on the design's terms: dark page, white corner brackets, back arrow and "Enter code instead". Kept upright by the manifest. */
class ScanActivity : CaptureActivity() {
    override fun initializeContent(): DecoratedBarcodeView {
        setContentView(R.layout.scan_capture)
        findViewById<View>(R.id.scan_back).setOnClickListener { finish() }
        findViewById<View>(R.id.scan_alt).setOnClickListener { ScanChoice.showCode = true; finish() }
        return findViewById(R.id.zxing_barcode_scanner)
    }
}
