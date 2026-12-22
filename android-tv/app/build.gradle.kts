// 📘 app/build.gradle.kts: a "receita" do APK.
//    - applicationId: identidade do app na TV (não mude depois de instalar, senão vira outro app).
//    - minSdk 24 = Android 7 ou mais novo (praticamente todas as TVs Android, Google TV e Fire TV atuais).
//    - versionCode: número da versão; o GitHub usa o número da execução, então cada APK novo instala por cima.
//    - Assinatura: com os segredos KEYSTORE_* no GitHub, o APK sai sempre com a MESMA chave (atualizações
//      instalam por cima). Sem eles, sai com uma chave temporária e cada atualização exige desinstalar antes.
//    - Bibliotecas: Media3/ExoPlayer (player do Android: HLS, MPEG-TS, MP4) e AndroidX WebKit (abre a página).
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

val runNumber = (System.getenv("VERSION_CODE") ?: "1").toInt()
val keystore: String? = System.getenv("KEYSTORE_FILE")?.takeIf { it.isNotBlank() }  // vazio = chave temporária

android {
    namespace = "com.fredleal.greedytv"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.fredleal.greedytv"
        minSdk = 24
        targetSdk = 35
        versionCode = runNumber
        versionName = "1.0.$runNumber"
    }

    signingConfigs {
        create("release") {
            if (keystore != null) {
                storeFile = file(keystore)
                storePassword = System.getenv("KEYSTORE_PASSWORD")
                keyAlias = System.getenv("KEY_ALIAS")
                keyPassword = System.getenv("KEY_PASSWORD") ?: System.getenv("KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            signingConfig = if (keystore != null) signingConfigs.getByName("release") else signingConfigs.getByName("debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }

    // 📘 a checagem automática de estilo (lint) não deve impedir o APK de sair
    lint {
        abortOnError = false
        checkReleaseBuilds = false
    }
}

dependencies {
    implementation("androidx.media3:media3-exoplayer:1.5.1")
    implementation("androidx.media3:media3-exoplayer-hls:1.5.1")
    implementation("androidx.media3:media3-ui:1.5.1")
    implementation("androidx.webkit:webkit:1.12.1")
    implementation("androidx.annotation:annotation-experimental:1.4.1")   // @OptIn do Media3
}
