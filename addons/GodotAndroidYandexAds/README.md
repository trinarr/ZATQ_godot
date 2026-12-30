# Godot Android Yandex Ads для ZATQ

Основа — `noctisalamandra/godot-yandex-ads-android` (MIT). Ветка квеста использует Godot 4.8 и Yandex Mobile Ads Mediation 8.8.1.0. Сборка описана в [Android Release](../../docs/ANDROID_RELEASE.md).

`YandexAdsService` получает разрешение от `GameServices`. После инициализации загружаются доступные полноэкранные форматы. Настройки повторов лежат в `data/ad_recovery.json`.

- `show_banner()`, `hide_banner()`, `remove_banner()` управляют баннером. Поздняя загрузка скрытого баннера не включает показ.
- `show_interstitial(placement)` возвращает false, если показ сейчас невозможен. Навигация не должна ждать загрузки.
- `show_rewarded_video(request_id, placement, validator)` может принять запрос в очередь. Передавайте уникальный ID и проверку актуальности. При уходе отменяйте ожидающий запрос через `cancel_pending_rewarded_request(request_id)`.
- `rewarded_for_request` может прийти после закрытия. Фильтр последних 32 показов действует в памяти. Для игровых выплат потребуется отдельная идемпотентная запись в сохранении.

К сюжетным переходам показы и выплаты не подключены.
