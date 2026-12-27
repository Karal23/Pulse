plugins {
    id("com.android.application") version "8.10.1"
    id("org.jetbrains.kotlin.android") version "2.1.21"
    id("org.jetbrains.kotlin.plugin.compose") version "2.1.21"
}

android {
    namespace = "cc.pulsemonitor.pulse"
    compileSdk = 36

    defaultConfig {
        applicationId = "cc.pulsemonitor.pulse"
        minSdk = 28
        targetSdk = 36
        versionCode = 15
        versionName = "7.0.0"
        manifestPlaceholders["pulseLabel"] = "Pulse"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
    sourceSets.getByName("main").assets.srcDir("../Resources/Fonts")
    sourceSets.getByName("androidTest").assets.srcDir("../Themes")
    buildTypes {
        debug {
            applicationIdSuffix = ".experiment"
            manifestPlaceholders["pulseLabel"] = "Pulse Lab"
        }
    }
    // The Swift SDK and the matching NDK already strip these two libraries.
    packaging.jniLibs.keepDebugSymbols += setOf("**/libPulseAndroid.so", "**/libc++_shared.so")
    buildFeatures {
        compose = true
        buildConfig = true
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin { jvmToolchain(21) }

tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
    compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2025.05.01"))
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.activity:activity-compose:1.10.1")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.9.0")
    implementation("androidx.lifecycle:lifecycle-viewmodel-ktx:2.9.0")
    testImplementation("junit:junit:4.13.2")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    androidTestImplementation("androidx.test:runner:1.6.2")
}

val pulseAbis = providers.gradleProperty("pulse.abis").orElse("arm64-v8a,x86_64").get().split(",")

android.defaultConfig.ndk.abiFilters.addAll(pulseAbis)

for (variant in listOf("debug", "release")) {
    val title = variant.replaceFirstChar { it.uppercase() }
    val destination = layout.buildDirectory.dir("native/$variant")
    val compileSwift =
        tasks.register<Exec>("compile${title}Swift") {
            inputs.files("../Package.swift", "../Scripts/android-core.sh")
            listOf("../Sources/PulseCore", "../Sources/PulseJNI", "../Sources/Pulse/Android")
                .forEach { inputs.dir(it) }
            inputs.files(
                fileTree("../Sources/Pulse") {
                    include("Monitor.swift", "*Preview.swift", "PreviewProtocol.swift")
                }
            )
            inputs.property("abis", pulseAbis)
            outputs.dir(destination)
            commandLine("bash", "../Scripts/android-core.sh", variant, *pulseAbis.toTypedArray())
        }
    android.sourceSets.getByName(variant).jniLibs.srcDir(destination)
    tasks.matching { it.name == "pre${title}Build" }.configureEach { dependsOn(compileSwift) }
}
