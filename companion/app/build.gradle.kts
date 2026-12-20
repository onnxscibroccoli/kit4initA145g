plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}
android {
    namespace = "com.onnxscibroccoli.disumanager"
    compileSdk = 35
    defaultConfig {
        applicationId = "com.onnxscibroccoli.disumanager"
        minSdk = 26
        targetSdk = 35
        versionCode = 3
        versionName = "0.3.0-phase3"
    }
    buildTypes { release { isMinifyEnabled = false } }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    kotlinOptions { jvmTarget = "17" }
}
