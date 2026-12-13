package com.reported.nativeandroid.remoteconfig

import com.google.firebase.remoteconfig.FirebaseRemoteConfig
import com.google.firebase.remoteconfig.FirebaseRemoteConfigSettings
import com.google.firebase.remoteconfig.ConfigUpdate
import com.google.firebase.remoteconfig.ConfigUpdateListener
import com.google.firebase.remoteconfig.FirebaseRemoteConfigException
import com.reported.nativeandroid.BuildConfig
import com.reported.shared.model.Catalogs
import com.reported.shared.model.ComplaintCategory
import com.reported.shared.model.RemoteConfigDefaults
import com.reported.shared.model.RemoteConfigKeys
import com.reported.shared.model.RemoteConfigOverrides
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

data class RemoteConfigSnapshot(
    val readOnly: Boolean = RemoteConfigOverrides.readOnly,
    val complaintCategories: List<ComplaintCategory> = Catalogs.complaintCategories,
    val showComplaintImages: Boolean = RemoteConfigOverrides.showComplaintImages,
    val enableLive: Boolean = RemoteConfigOverrides.enableLive,
    val enableMediaScanner: Boolean = RemoteConfigOverrides.enableMediaScanner,
    val enableOfflinePhotoProcessing: Boolean = RemoteConfigOverrides.enableOfflinePhotoProcessing,
    val systemNotice: String = RemoteConfigOverrides.systemNotice
)

object ReportedRemoteConfig {
    private var initialized = false
    private val _snapshot = MutableStateFlow(RemoteConfigSnapshot())
    val snapshot: StateFlow<RemoteConfigSnapshot> = _snapshot.asStateFlow()

    fun initialize() {
        if (initialized) return
        initialized = true
        val remoteConfig = FirebaseRemoteConfig.getInstance()
        remoteConfig.setConfigSettingsAsync(
            FirebaseRemoteConfigSettings.Builder()
                .setMinimumFetchIntervalInSeconds(if (BuildConfig.DEBUG) 0 else 3600)
                .build()
        )
        remoteConfig.setDefaultsAsync(defaults())
        apply(remoteConfig)
        remoteConfig.fetchAndActivate().addOnCompleteListener {
            apply(remoteConfig)
        }
        remoteConfig.addOnConfigUpdateListener(object : ConfigUpdateListener {
            override fun onUpdate(configUpdate: ConfigUpdate) {
                remoteConfig.activate().addOnCompleteListener { apply(remoteConfig) }
            }
            override fun onError(error: FirebaseRemoteConfigException) {
                // Keep the last activated policy if Firebase is unavailable.
            }
        })
    }

    private fun apply(remoteConfig: FirebaseRemoteConfig) {
        RemoteConfigOverrides.applyMediaUploadLimit(remoteConfig.getString(RemoteConfigKeys.MEDIA_UPLOAD_MAX_MB))
        RemoteConfigOverrides.apply(
            apiBaseUrl = null,
            // Local debug testing must not be redirected by cached or fetched production config.
            parseServerUrl = if (BuildConfig.DEBUG) BuildConfig.PARSE_SERVER_URL
                else remoteConfig.getString(RemoteConfigKeys.PARSE_SERVER_URL),
            complaintCategoriesJson = remoteConfig.getString(RemoteConfigKeys.COMPLAINT_CATEGORIES),
            reportStatusesJson = remoteConfig.getString(RemoteConfigKeys.REPORT_STATUSES),
            showComplaintImages = remoteConfig.getBoolean(RemoteConfigKeys.SHOW_COMPLAINT_IMAGES).toString(),
            enableLive = remoteConfig.getBoolean(RemoteConfigKeys.ENABLE_LIVE).toString(),
            enableMediaScanner = remoteConfig.getBoolean(RemoteConfigKeys.ENABLE_MEDIA_SCANNER).toString(),
            enableOfflinePhotoProcessing = remoteConfig.getBoolean(RemoteConfigKeys.ENABLE_OFFLINE_PHOTO_PROCESSING).toString(),
            systemNotice = remoteConfig.getString(RemoteConfigKeys.SYSTEM_NOTICE),
            readOnly = remoteConfig.getBoolean(RemoteConfigKeys.READ_ONLY).toString()
        )
        _snapshot.value = RemoteConfigSnapshot(
            readOnly = RemoteConfigOverrides.readOnly,
            complaintCategories = Catalogs.complaintCategories,
            showComplaintImages = RemoteConfigOverrides.showComplaintImages,
            enableLive = RemoteConfigOverrides.enableLive,
            enableMediaScanner = RemoteConfigOverrides.enableMediaScanner,
            enableOfflinePhotoProcessing = RemoteConfigOverrides.enableOfflinePhotoProcessing,
            systemNotice = RemoteConfigOverrides.systemNotice
        )
    }

    private fun defaults(): Map<String, Any> = mapOf(
        RemoteConfigKeys.MEDIA_UPLOAD_MAX_MB to RemoteConfigDefaults.MEDIA_UPLOAD_MAX_MB,
        RemoteConfigKeys.READ_ONLY to RemoteConfigDefaults.READ_ONLY,
        RemoteConfigKeys.PARSE_SERVER_URL to BuildConfig.PARSE_SERVER_URL.ifBlank { RemoteConfigDefaults.PARSE_SERVER_URL },
        RemoteConfigKeys.COMPLAINT_CATEGORIES to RemoteConfigDefaults.complaintCategoriesJson,
        RemoteConfigKeys.REPORT_STATUSES to RemoteConfigDefaults.reportStatusesJson,
        RemoteConfigKeys.SHOW_COMPLAINT_IMAGES to BuildConfig.SHOW_COMPLAINT_IMAGES,
        RemoteConfigKeys.ENABLE_LIVE to BuildConfig.ENABLE_LIVE,
        RemoteConfigKeys.ENABLE_MEDIA_SCANNER to RemoteConfigDefaults.ENABLE_MEDIA_SCANNER,
        RemoteConfigKeys.ENABLE_OFFLINE_PHOTO_PROCESSING to RemoteConfigDefaults.ENABLE_OFFLINE_PHOTO_PROCESSING,
        RemoteConfigKeys.SYSTEM_NOTICE to RemoteConfigDefaults.SYSTEM_NOTICE
    )
}
