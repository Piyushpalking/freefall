package run.freefall.freefall_mobile

import android.accessibilityservice.AccessibilityService
import android.graphics.Rect
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo

/**
 * Optional, user-enabled, read-only AccessibilityService for Freefall Android.
 *
 * Security invariants (mirroring Freefall SECURITY.md):
 * - Disabled by default; requires explicit opt-in in Android Settings.
 * - Password / sensitive fields are NEVER read or emitted.
 * - Never performs gestures or injects input without separate user authorization.
 */
class FreefallAccessibilityService : AccessibilityService() {
    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        // Read-only on-demand snapshot; no background event streaming.
    }

    override fun onInterrupt() {
        // No pending actions to cancel.
    }

    override fun onDestroy() {
        if (instance === this) {
            instance = null
        }
        super.onDestroy()
    }

    fun snapshotElements(maxNodes: Int = 120): List<Map<String, Any?>> {
        val root = rootInActiveWindow ?: return emptyList()
        val out = ArrayList<Map<String, Any?>>()
        var nextNumber = 1

        fun walk(node: AccessibilityNodeInfo?, depth: Int) {
            if (node == null || out.size >= maxNodes || depth > 14) return
            if (node.isPassword) {
                // Strictly skip password fields and everything inside them.
                return
            }
            val bounds = Rect()
            node.getBoundsInScreen(bounds)
            val label = node.contentDescription?.toString()?.take(160)
            val text = node.text?.toString()?.take(160)
            val role = node.className?.toString()?.substringAfterLast('.') ?: "view"
            if (node.isClickable || !label.isNullOrBlank() || !text.isNullOrBlank()) {
                out.add(
                    mapOf(
                        "n" to nextNumber++,
                        "role" to role,
                        "title" to text,
                        "label" to label,
                        "id" to node.viewIdResourceName,
                        "enabled" to node.isEnabled,
                        "x" to bounds.left,
                        "y" to bounds.top,
                        "w" to bounds.width(),
                        "h" to bounds.height(),
                    ),
                )
            }
            for (i in 0 until node.childCount) {
                walk(node.getChild(i), depth + 1)
                if (out.size >= maxNodes) break
            }
        }

        walk(root, 0)
        return out
    }

    companion object {
        @Volatile
        var instance: FreefallAccessibilityService? = null

        val isConnected: Boolean
            get() = instance != null
    }
}
