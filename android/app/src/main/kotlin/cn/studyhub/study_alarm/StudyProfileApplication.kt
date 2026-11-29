package cn.studyhub.study_alarm

import android.app.Application
import android.content.Context
import android.os.Build
import android.webkit.WebView

class StudyProfileApplication : Application() {
    var activeProfile = ""
        private set

    override fun onCreate() {
        super.onCreate()
        if (Build.VERSION.SDK_INT < 28) return
        val active = getSharedPreferences("study-profiles", Context.MODE_PRIVATE).getString("selected", "").orEmpty()
        if (Regex("^[0-9a-f]{24}$").matches(active)) {
            WebView.setDataDirectorySuffix("study_$active")
            activeProfile = active
        }
    }

    fun selectProfile(id: String): Boolean {
        if (Build.VERSION.SDK_INT < 28 || id.isNotEmpty() && !Regex("^[0-9a-f]{24}$").matches(id)) return false
        return getSharedPreferences("study-profiles", Context.MODE_PRIVATE).edit().putString("selected", id).commit()
    }
}
