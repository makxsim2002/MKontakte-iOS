# MKontakte — Нативное iOS-приложение (iPhone / iPad)

Готовый проект для **Xcode** (Swift 5, iOS 15+), оборачивающий `https://mkontakte.ru` в нативное приложение для iPhone и iPad.

## Что уже встроено
1. **Никаких повторных запросов микрофона и камеры:**
   - При первом запуске iOS запрашивает доступ к микрофону и камере **один раз** на уровне приложения.
   - Внутри `WKWebView` реализован `requestMediaCapturePermissionFor` с автоматическим `decisionHandler(.grant)` для `mkontakte.ru` — окно «запрашивает доступ к микрофону» больше никогда не появится ни в звонке, ни при возврате с рабочего стола.
2. **Фоновый режим звонков (`UIBackgroundModes: audio, voip` + `AVAudioSession`):**
   - Сессия `.playAndRecord` с режимом `.videoChat` и поддержкой Bluetooth/динамика удерживает микрофон и звук при выходе на рабочий стол.
   - Включён нативный `allowsPictureInPictureMediaPlayback = true` и `com.apple.developer.avfoundation.multitasking-camera-access` для работы камеры в PiP.

## Как собрать и установить на iPhone
1. Распакуйте `MKontakte-iOS-Native.zip` на Mac и откройте `MKontakte.xcodeproj` в **Xcode** (или соберите `.ipa` в облаке через **Codemagic** / **GitHub Actions**).
2. В разделе **Signing & Capabilities** выберите ваш **Team (Apple ID)** и при необходимости измените **Bundle Identifier** (например, `ru.mkontakte.myphone`).
   - *Примечание:* если используете бесплатный Apple ID, удалите ключ `com.apple.developer.avfoundation.multitasking-camera-access` из `MKontakte.entitlements` (он доступен только для платного Apple Developer аккаунта — фоновый звук и однократные разрешения продолжат работать полностью).
3. Подключите iPhone по кабелю и нажмите **Run (▶)** в Xcode (или экспортируйте `.ipa` для установки через AltStore / Sideloadly / TestFlight).
