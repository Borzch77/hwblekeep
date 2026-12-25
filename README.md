# hwblekeep 4.0.0

Root-модуль KernelSU/Magisk для поддержания BLE-соединения Huawei Health с часами.
Версия 4.0.0 — **экономичный event-driven режим (eco)**: CPU-экономия важнее постоянной
связи, модуль никогда не мешает пользователю и не запускает Health при включённом экране.

## Что изменилось в 4.0.0

- **State machine** `alive / dead_pending / idle_armed / attempting / verifying` + backoff.
  Пока основной процесс `com.huawei.health` жив (`alive`) — ничего не делается: никаких
  nudge/activity, периодического `dumpsys bluetooth_manager` и `wait_connected`.
- **Запуск только при выключенном экране.** При включённом или неизвестном состоянии экрана
  попытка запрещена (`dead_pending`). Простой при активном пользователе не ограничен:
  отсчёт 5 минут начинается с момента выключения экрана.
- **Простой ≤ 5 минут** в простое: после смерти основного процесса и выключения экрана —
  одна попытка через `IDLE_HOLD=60` с (кап 60 с), проверка PID через `IDLE_VERIFY=15` с
  (только `pidof`, без dumpsys BT). После запуска возвращается launcher HOME, чтобы при
  разблокировке не был виден Health.
- **Backoff** после неудач: 15 мин → 30 мин → 1 ч → 2 ч (кап, `IDLE_RETRY_SCHEDULE="900
  1800 3600 7200"`), успех сбрасывает backoff. Вторая попытка в пределах 5 минут — только
  если первая упала с crash и выполнен перенос повреждённого LSPatch-кэша (cooldown 6 ч).
- **Один watcher** `bin/event-watch.sh`: `logcat -b events -v brief -s am_proc_died am_kill
  am_proc_start screen_toggled am_crash` с C-фильтром по тегам, разбор только shell builtins
  (без awk, spawn на чужие события и dumpsys). Учитывается только основной процесс
  `,com.huawei.health,` (не `:PhoneService`/`:DaemonService`).
- **Удалён notification-first цикл**: удалены `notify-watch.sh` и `notify-trigger.sh`,
  убраны периодический `INTERVAL`-цикл, 5-секундный опрос `wait_connected` и wake-lock
  попыток. `ENABLE_NOTIFY_WATCH=0`, `ENABLE_LOCATION=0`, `NUDGE_METHOD=none`,
  `ENABLE_BT_RESET=0`, `INTERVAL=0` по умолчанию. Один `sleep`-процесс; таймеры — по
  `/proc/uptime`.
- **Память**: `ENABLE_PROTECT=0` по умолчанию (oom_score_adj не меняется, cgroup не
  размораживается). `ENABLE_PROTECT=1` закрепляет процесс в памяти — использовать только
  с `MODE=minimal` и `OOM_ADJ=200` (не 0), иначе растёт давление на память. Опциональный
  `ENABLE_TRIM=0`: при выключенном экране, зарядке и RSS ≥ `TRIM_RSS_KB=180000` кБ раз в
  `TRIM_INTERVAL=43200` с (12 ч) — один `am send-trim-memory <pid> COMPLETE`, без убийства.
- **LSPatch-кэш**: один перенос `/data/user/0/<APP>/cache/lspatch` в
  `/data/local/tmp/hwblekeep-lspatch-backup-*` только при мёртвом процессе (cooldown 6 ч),
  данные приложения не трогаются; серия быстрых повторов исключена (один запуск под lock).
- **Ручной путь сохранён**: `hwblekeep check --force`, `nudge` (с `HW_MANUAL=1`) и кнопка
  reconnect в WebUI — только по явной команде пользователя (WebUI reconnect: location/BT
  reset выключены, ожидание 20 с). Временная локация осталась только в ручном legacy-пути
  при `ENABLE_LOCATION=1`.

## Устройства и совместимость

Конфигурация находится в `/data/adb/hwblekeep/config.conf`; существующие значения при
обновлении сохраняются, новые ключи только добавляются. Миграция `.migrated_v400` переводит
нетронутый конфиг v3 (`MODE=balanced` + `ENABLE_NOTIFY_WATCH=1`) на eco-дефолты; иной
пользовательский конфиг сохраняется.

- `WATCH_ADDR=auto` или пустое значение: принять реальный MAC из активного GATT-блока `APP`.
  Пустая подстрока сама по себе совпадение не даёт. Удобно для одного устройства.
- Полный MAC или суффикс: `WATCH_ADDR=11:22:33:44:55:66` либо `WATCH_ADDR=55:66`.
- Несколько устройств: `WATCH_ADDR="11:22:33:44:55:66,aa:bb:cc:dd:ee:ff"` (пробелы тоже
  допустимы).
- `WATCH_NAME=""` — необязательный регистронезависимый фильтр имени, если имя присутствует
  в том же блоке `dumpsys`. Для нескольких устройств надёжнее явный список MAC.
- `APP` задаёт пакет. `ACTIVITY=auto` разрешает launcher-компонент (обычно `.MainActivity`)
  и запускает его явно; при ошибке используются implicit launcher Intent и `monkey`
  (с сохранением/восстановлением автоповорота). Жёсткая привязка к `.MainActivity` не нужна.

Если пакет отсутствует, фильтр невалиден или формат GATT не распознан, статус показывает
`connected=unknown`/`degraded=...`: nudge, временная локация и BT reset не выполняются.
Для `auto` при нескольких одновременно подключённых BLE-устройствах Health возможен выбор
не часов; в такой конфигурации обязателен явный MAC/список.

### Матрица проверки

| Конфигурация | Статус |
|---|---|
| Infinix X6710, Android 14, KSU Next, Health 15.1.4.340, suffix `ba:56` | Live: v3.0.2 negative-path OK; reconnect ранее проверен на v1.2.0/v2.0.0; v4.0.0 — sandbox-тесты OK, live-замер по согласованию |
| Другой полный MAC, список, auto, пустой MAC, name mismatch | Fixture-регрессии: OK; live при `connected=0` ложных срабатываний нет |
| Другой/отсутствующий пакет, отсутствующий GATT/Scanner, высокий Active Time | Fixture-регрессии: OK; missing APP проверен live |
| Auto при реально подключённых новых часах | **Нужна проверка при следующем подключении** |
| Другие версии Health/Android, Magisk и другие реализации KSU | **Не проверено**; предусмотрена safe degradation |
| Legacy PullPackageService/service action | **Не проверено на других версиях**; предпочтителен activity/launcher |

## Режимы

Команда `hwblekeep mode <m>` перезаписывает конфиг пресетом и перезапускает daemon;
неверный режим конфиг не меняет.

- `eco` (по умолчанию) — event-driven, запуск только в простое, без локации/BT reset/
  приоритетов и без закрепления памяти.
- `minimal` — как eco; допустим для `ENABLE_PROTECT=1` с `OOM_ADJ=200`.
- `balanced` — legacy-профиль с ручным nudge/location (`ENABLE_LOCATION=1`,
  `NUDGE_METHOD=activity`), но фоновый запуск по-прежнему только при выключенном экране.
- `aggressive` — balanced + BT reset после 20 мин без связи, cooldown 30 мин; не выполняется
  при отсутствующем приложении или неподдерживаемом детекторе.

## Установка

```sh
su -c 'ksud module install /storage/emulated/0/Documents/hwblekeep/v4.0.0/hwblekeep-v4.0.0.zip'
su -c 'sh /data/adb/modules/hwblekeep/bin/hwblekeep restart'
```

При обновлении с v3 удалённые `notify-watch.sh`/`notify-trigger.sh` нужно убрать из live
вручную или быстрым live-sync (см. раздел «Управление и проверки»). После установки через
`modules_update` может потребоваться перезагрузка/синхронизация из
`/data/adb/modules_update/hwblekeep/`. Лог: `/data/adb/hwblekeep/log`. Глобальной команды
`hwblekeep` нет — используйте полный путь.

## KSU WebUI

Открытие: **KernelSU Next → Модули → HwBleKeep → WebUI** (значок браузера на карточке
модуля). Файл интерфейса: `/data/adb/modules/hwblekeep/webroot/index.html`; внешние
ресурсы/CDN не нужны.

Dashboard показывает connection/unknown, daemon/watcher PID+alive, eco-состояние
(`eco_state`), `screen_on`, ближайший idle-таймер (`next_idle_in`), попытки/backoff, trim,
scan/Active Time, masked MAC, Health version/activity, mode/config, Bluetooth/location,
последние события и статистику reconnect/nudge/attempt/success/fail. Записи выполняются
атомарно только на переходах/попытках, хранятся 20 событий, не на каждый refresh.

Кнопки: start/stop/restart, selftest, безопасный reconnect (до 20 с, location/BT reset
выключены), mode и подтверждаемый сброс статистики. Backend имеет строгий whitelist и
timeouts. В обычном браузере live-данные/управление недоступны без KSU root bridge; это
отображается отдельным notice. Полные логи и секреты интерфейс не показывает. UI использует
системную светлую/тёмную тему, показывает loading/error/stale и обновляется каждые 60 с при
связи (15 с без связи).

## Управление и проверки

```sh
su -c 'sh /data/adb/modules/hwblekeep/bin/hwblekeep status'
su -c 'sh /data/adb/modules/hwblekeep/bin/hwblekeep check --force'
su -c 'sh /data/adb/modules/hwblekeep/bin/hwblekeep test'
su -c 'sh /data/adb/modules/hwblekeep/bin/hwblekeep mode eco'
su -c 'sh /data/adb/modules/hwblekeep/bin/hwblekeep stop'
su -c 'sh /data/adb/modules/hwblekeep/bin/hwblekeep start'
```

Кнопка **KSU Action** и прямой `/data/adb/modules/hwblekeep/action.sh` выводят быстрый
read-only статус и завершаются; forced reconnect они не запускают. Для этого используйте
`check --force` отдельно. `test live` может временно включить локацию (только при
`ENABLE_LOCATION=1`) и запускается только по согласованию.

Быстрое live-обновление без перезагрузки:

```sh
su -c 'S=/data/data/com.termux/files/home/hwblekeep/src; M=/data/adb/modules/hwblekeep; cp -f "$S/module.prop" "$S/config.conf" "$S/service.sh" "$S/action.sh" "$S/uninstall.sh" "$S/README.md" "$M/" && cp -f "$S/bin/"* "$M/bin/" && rm -f "$M/bin/notify-watch.sh" "$M/bin/notify-trigger.sh" && chmod 755 "$M/bin/"* "$M/"*.sh && sh "$M/bin/hwblekeep" restart'
```

## Ограничения

- Health не запускается при включённом экране: простой при активном пользователе не ограничен
  5 минутами (отсчёт идёт с момента выключения экрана).
- Запуск без Activity невозможен (launcher/Activity в простое); экран не зажигается, после
  запуска возвращается launcher HOME.
- Модуль не создаёт соединение сам, а помогает Health выполнить запуск/сканирование.
- Временная локация в eco-режиме не используется; в ручном legacy-пути другие приложения
  могут её использовать, пока она включена.
- Другие прошивки могут иначе оформлять `dumpsys bluetooth_manager`; неизвестный формат
  приводит к безопасной паузе, а не к kill/reset.
- Отсутствие reconnect, когда часы выключены или далеко, не является ошибкой keepalive.
- Sandbox-тесты v4.0.0: `tests/test_regressions.sh`, `test_compat.sh`, `test_revive.sh`,
  `test_webui.sh`, `test_idle.sh`, `test_eco.sh`; `test_location_path.sh` — ручной legacy.
