package io.remls.thoth

import android.app.Activity
import android.content.Intent
import android.os.Bundle

// Takes what other apps share and hands it to MainActivity in its own task.
// An app that shares for a result starts its target inside its own task,
// whatever launch mode the target has.
class ShareActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) {
            val read = intent.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION
            startActivity(
                Intent(intent)
                    .setClass(this, MainActivity::class.java)
                    .setFlags(Intent.FLAG_ACTIVITY_NEW_TASK or read),
            )
        }
        finish()
    }
}
