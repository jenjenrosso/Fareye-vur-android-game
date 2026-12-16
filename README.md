# 🐭 Fareye Vur (Whack-a-Mole)

Jetpack Compose ile yazılmış, harici görsel/ses dosyası gerektirmeyen tam çalışır Android oyunu.

- 🐭 Normal fare +10, 🌟 altın fare +30, 💣 bomba -20
- Süre azaldıkça hızlanma (45 sn, son 18 sn'de 2 hedef)
- Titreşim (haptic feedback) + dahili ses (ToneGenerator)
- En yüksek skor (SharedPreferences)

## Derleme

Gerekenler: JDK 17, Android SDK (API 34), Gradle 8.7

```bash
# Windows (PowerShell)
$env:ANDROID_HOME = "$env:LOCALAPPDATA\Android\Sdk"
./gradlew assembleDebug
# APK: app/build/outputs/apk/debug/app-debug.apk
```

İmzalı AAB için Android Studio: Build > Generate Signed App Bundle.

Paket adı: `com.jenjenrosso.fareyevur` (Play Store'da değiştirilemez).
