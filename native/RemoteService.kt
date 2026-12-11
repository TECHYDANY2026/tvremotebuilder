package com.example.tv_remote

import android.accessibilityservice.AccessibilityService
import android.content.Intent
import android.os.Bundle
import android.view.View
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo

class RemoteService : AccessibilityService() {
    companion object { var inst: RemoteService? = null }
    override fun onServiceConnected() { inst = this }
    override fun onUnbind(i: Intent?): Boolean { inst = null; return super.onUnbind(i) }
    override fun onAccessibilityEvent(e: AccessibilityEvent?) {}
    override fun onInterrupt() {}

    fun hasField(): Boolean =
        rootInActiveWindow?.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)?.isEditable == true

    fun setText(t: String): Boolean {
        val f = rootInActiveWindow?.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: return false
        val b = Bundle()
        b.putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, t)
        return f.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, b)
    }

    fun press(k: String) {
        when (k) {
            "home" -> performGlobalAction(GLOBAL_ACTION_HOME)
            "back" -> performGlobalAction(GLOBAL_ACTION_BACK)
            "voice" -> try {
                startActivity(Intent(Intent.ACTION_VOICE_COMMAND).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            } catch (t: Throwable) {}
            "ok" -> {
                val root = rootInActiveWindow ?: return
                val f = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
                    ?: root.findFocus(AccessibilityNodeInfo.FOCUS_ACCESSIBILITY)
                f?.performAction(AccessibilityNodeInfo.ACTION_CLICK)
            }
            else -> {
                val d = when (k) {
                    "up" -> View.FOCUS_UP
                    "down" -> View.FOCUS_DOWN
                    "left" -> View.FOCUS_LEFT
                    else -> View.FOCUS_RIGHT
                }
                val root = rootInActiveWindow ?: return
                val cur = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: root
                cur.focusSearch(d)?.performAction(AccessibilityNodeInfo.ACTION_FOCUS)
            }
        }
    }
}
