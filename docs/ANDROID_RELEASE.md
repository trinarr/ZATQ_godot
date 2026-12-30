# Android на Godot 4.8

Основной пресет `Zombie Apocalypse: The Quest` исключает консоль и редакторские ресурсы. Плагин `release_guard` временно убирает отладочные autoload и настройки из экспортируемого проекта. Для отладки с консолью используйте `Zombie Apocalypse: The Quest DEV` с `--export-debug`. У него отдельный идентификатор с суффиксом `.dev` и отдельные данные. Для публикации используйте только основной пресет.

## Предварительная компиляция сюжета

При экспорте основного пресета и DEV плагин `release_guard` проверяет все графы, компилирует экраны и сравнивает прочитанный обратно результат с исходным. Зарезервированный файл `data/story_compiled.bin` создаётся только в пакете. Не добавляйте его в исходники. После изменения графов повторите экспорт. При несовместимом изменении структуры экранов обновите `FORMAT` в `scripts/core/story_bundle.gd` и ожидаемую версию в `tools/verify_release_export.py`. Версия сохранений задаётся отдельно.

ZIP и APK проверяются по списку и содержимому исходных JSON, версии пакета и контрольным суммам графов и бинарных данных. При ошибке проверки сборку нужно пересобрать. Перед выпуском на устройстве проверьте запуск новой игры и продолжение, отсутствие предупреждения `Incompatible story bundle` и время подготовки Quest в DEV.

## Индекс графики сюжета

При каждом экспорте, включая DEV, `release_guard` сканирует описания компонентов и анимаций, проверяет перечень имён после сериализации и добавляет `data/story_art_index.idx` прямо в пакет. Это зарезервированный путь. Не создавайте файл в исходниках. Для обновления индекса достаточно повторного экспорта.

В редакторе и при запуске из исходников используются полные описания. При отсутствии или повреждении индекса игра также читает описания. Проверка графов и поиск отдельных изображений и звуков сохраняются. После экспорта запустите `tools/verify_release_export.py` по инструкции ниже. Проверка сравнивает содержимое описаний с проектом и независимо сверяет отсортированные имена и контрольную сумму индекса. Сборку с ошибкой нужно пересобрать.

## Шаблон

Установите Android Build Template из Godot 4.8 stable. Сохраните исходный `android/build/libs/release/godot-lib.template_release.aar` под именем `build/godot-lib.official_4.8_release.aar`. После переустановки шаблона повторите установку облегчённого AAR. Debug использует штатный движок.

Проверенный release AAR можно использовать повторно. Для самостоятельной сборки нужны чистые исходники Godot 4.8 stable на commit из [сборщика](../tools/build_godot_android_release.py), SCons, NDK 29.0.14206865 и Swappy из `misc/scripts/install_swappy_android.py`. [Профиль](../tools/godot_android_release_profile.py) оптимизирует размер и отключает 3D, физику и навигацию 2D. При добавлении зависимостей от этих модулей пересмотрите профиль. Формат метаданных совместим с Word Trials.

```powershell
python tools/build_godot_android_release.py --source C:/src/godot-4.8 --android-sdk C:/SDK/Android --base-aar build/godot-lib.official_4.8_release.aar --jobs 6
python tools/build_godot_android_release.py --verify-installed --base-aar build/godot-lib.optimized_release.aar
```

После успешной проверки скопируйте оптимизированный файл на место release AAR в локальном шаблоне. Запустите проверку установленной библиотеки.

```powershell
python tools/build_godot_android_release.py --verify-installed
```

## Проверки

До экспорта выполните импорт ресурсов Godot 4.8. Проверяйте [изолированные тесты](TECHNICAL_TESTS.md) отдельно. Локальные ключи и пароли не добавляйте в проект. Для проверки без ключа в отдельной копии отключите `package/signed`. Неподписанный APK не предназначен для установки.

```powershell
godot --headless --editor --import
godot --headless --export-pack "Zombie Apocalypse: The Quest" build/quest.zip
python tools/verify_release_export.py build/quest.zip
godot --headless --export-release "Zombie Apocalypse: The Quest" build/quest.apk
python tools/verify_release_export.py build/quest.apk --aapt C:/SDK/Android/build-tools/36.1.0/aapt.exe
```

Проверка ZIP охватывает ресурсы, графы, переводы и настройки autoload. Для APK дополнительно проверяются package ID, SDK, отсутствие флага отладки и соответствие библиотек Godot четырёх ABI установленному AAR. Отдельно проверяйте подпись, журнал экспорта и запуск на устройстве. AAB этим инструментом не проверяется.

## Реклама и аналитика

После установки Android Build Template выполните подготовку Gradle. Для пересборки AAR после изменения Java используйте JDK 17, Android SDK 36 и Gradle 8.14.9.

```powershell
python tools/prepare_yandex_android.py
python tools/prepare_yandex_android.py --check
python tools/build_android_plugins.py --gradle C:/gradle-8.14.9/bin/gradle.bat --sdk C:/SDK/Android
```

Debug и DEV используют демонстрационные блоки. Для обычного релиза нужен ровно один признак магазина `rustore` или `google_play` и его собственные ID в `data/ad_store_profiles.json`. По умолчанию они пусты. [Интерфейс рекламы](../addons/GodotAndroidYandexAds/README.md).

Firebase необязателен. Для подключения поместите конфигурацию квеста в игнорируемый `config/firebase/google-services.json`. Для двух пресетов зарегистрируйте оба package ID, включая вариант с суффиксом `.dev`. Подготовьте шаблон до экспорта и проверьте выбранный пресет.

```powershell
python tools/prepare_firebase_android.py
python tools/prepare_firebase_android.py --check
python tools/prepare_firebase_android.py --check --preset "Zombie Apocalypse: The Quest DEV"
```

Плагин Firebase подключается при наличии `android/build/google-services.json`. Для возврата к сборке без Firebase используйте чистый шаблон с повторной установкой облегчённого AAR и подготовкой Yandex. Проверка APK контролирует разрешение BILLING, регистрацию моста и отключение автозапуска ряда SDK. Проверьте согласие, отказ, отзыв и возврат из фона на устройстве с демонстрационными блоками. Для аналитики проверьте события в DebugView.

### Размер APK

В релизе без однозначно выбранного магазина и хотя бы одного заполненного ID экспортёр пропускает рекламный AAR и зависимости медиации. Debug, DEV и релиз с настроенными блоками включают полную медиацию. Firebase подключается независимо. После смены профиля повторите экспорт.

`verify_release_export.py` определяет ожидаемую комплектацию по основному пресету и профилю магазина, сверяет AndroidManifest и выводит размер APK в байтах по группам. Для проверки архивного APK другой комплектации укажите `--ads on` или `--ads off`. Сравнивайте одинаковые ABI, движок, тип сборки и подписи. Размер универсального APK не отражает размер установки из AAB.
