package eu.fotoly.fotoly_mobile

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var playBilling: PlayBilling? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if (packageName == "eu.fotoly.fotoly_mobile") {
            playBilling = PlayBilling(this, flutterEngine.dartExecutor.binaryMessenger)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        playBilling?.close()
        playBilling = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
