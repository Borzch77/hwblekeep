# hwblekeep 4.2.1

Root-модуль KernelSU/Magisk для поддержания BLE-соединения Huawei Health с часами.
Версия 4.2.1 — **экономичный event-driven режим (eco)**: CPU-экономия важнее постоянной
связи, модуль никогда не мешает пользователю и не запускает Health при включённом экране.

## Что изменилось в 4.2.1

- Метаданные модуля: автор указан как `Borzch77` (`author=Borzch77` в `module.prop`).
- Логика работы, конфигурация и интерфейс не менялись (исправление метаданных).

## Что изменилось в 4.2.0

- **WebUI-статус без внешних процессов на каждое поле**: JSON собирается shell builtins
  (`echo -n -E`) вместо внешнего `printf`; на `mksh` это убирает ~160 запусков toybox на
  запрос и снижает время/CPU статуса WebUI с ~2.5–4.5 с до ~0.4–0.5 с (без спавнов в фоне).
- **Экран по событиям**: если ROM присылает `screen_toggled` (модуль это запомнил в
  `screen_events_seen`), при мёртвом процессе и включённом экране daemon спит до события
  (один `sleep 86400`), без периодического `dumpsys power`. Опрос `SCREEN_RECHECK=120` с
  остаётся только как страховка для ROM без событий экрана.
- Тесты: WebUI 16/16 (запрет внешнего `printf/awk` в backend), eco 22/22 (нет периодического
  `dumpsys power` после события экрана); остальные наборы без регрессий.
- Исправлены мелочи документации: обезличен суффикс устройства в матрице проверки.

## Что изменилось в 4.1.0

- **Быстрый статус WebUI/CLI**: один снимок `dumpsys bluetooth_manager` разбирается одним
  проходом `awk` (GATT-связь, сканер, scan info, Classic BT, последнее событие); версия
  Health и activity кэшируются в `package.meta` и перечитываются только при смене APK/настройки
  или через 15 минут; проверка процессов идёт shell builtins без `timeout/cat/tr/grep`.
- **WebUI без блокирующего экрана**: загрузка/обновление показываются компактной строкой
  прогресса, старые данные остаются видны; действия (`restart`, `selftest`, `reconnect`,
  `mode`) идут с таймером и не закрывают интерфейс.
- **Исправленная статистика**: успешный reconnect/eco-revive переводит счётчик в состояние
  `connected`, поэтому время связи и доступность учитываются корректно; раздельно считаются
  `idle revive` и ручные попытки, среднее время revive, причины неудач (`launch`, `crash`,
  `no_link`, `link_lost`, `other`) и отдельный срез «с текущей версии»; события хранятся
  до 100 записей.
- **Понятные режимы**: `eco` — рекомендуемый; `minimal` — eco + разрешение ручного
  `ENABLE_PROTECT=1` с `OOM_ADJ=200`; `balanced/aggressive` — legacy-профили для ручных
  действий. Применение режима теперь меняет только ключи режима, сохраняя остальные
  настройки (APP/WATCH/расписания), и создаёт `config.conf.bak`.
- **Общий быстрый путь статуса** используется CLI и WebUI; сохранена совместимость с
  предыдущими tolerant-парсерами и eco-гарантиями (никаких фоновых `dumpsys`, wake-lock,
  периодического `INTERVAL`, запуска Health при включённом экране).

## Что изменилось в 4.0.1

- **Универсальность**: launcher-компонент определяется при каждой попытке (`cmd package
  resolve-activity` → `pm resolve-activity` → `cmd package query-activities`, текущий
  Android-пользователь); `APP=auto`; `app_pid` fallback по `/proc/*/cmdline`; GATT/сканеры
  терпимы к регистру/отступам/`Connections: N ...`; MAC с `:`/`-`/без разделителей и
  суффиксы; `screen_is_off` понимает Quiescent/Sleepless/mScreenOn; LSPatch-кэш ищется по
  `dataDir`; event-watch ловит `,APP,`/`,APP]`/` APP,`.
- **Статус связи**: активное GATT-соединение пакета считается подключением, даже если
  основной процесс Health умер, а связь держит служебный процесс (`:PhoneService`).
- **WebUI**: большие `dumpsys bluetooth_manager`/`package` (>128 КБ) сохраняются в файлы и
  больше не падают с `Argument list too long`; статус показывает реальные connected,
  версию Health и Bluetooth; убрана устаревшая заглушка `3.0.2`.
- Тесты: compat 31/31, revive 14/14, webui 12/12, regressions 13/13, idle 3/3, eco 21/21.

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
- **LSPatch-кэш**: один перенос `<dataDir>/cache/lspatch` (dataDir из PackageManager;
  fallback `/data/user/<user>/<APP>`, `/data/user/0/<APP>`, `/data/user_de/...`) в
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
  Пустая подстрока сама по себе совпадение не даёт. Подходит для любых часов и любых версий
  приложения — конкретная модель/адрес не зашиты.
- Полный MAC или суффикс в любом виде: `11:22:33:44:55:66`, `11-22-33-44-55-66` или
  `112233445566`; суффикс `55:66`. Разделители и регистр нормализуются.
- Несколько устройств: `WATCH_ADDR="11:22:33:44:55:66,aa:bb:cc:dd:ee:ff"` (пробелы тоже
  допустимы).
- `WATCH_NAME=""` — необязательный регистронезависимый фильтр имени, если имя присутствует
  в том же блоке `dumpsys`. Для нескольких устройств надёжнее явный список MAC.
- `APP` задаёт пакет; `APP=auto` выбирает установленный `com.huawei.health` или
  `com.hihonor.health`. `ACTIVITY=auto` разрешает launcher-компонент при **каждой** попытке
  (через `cmd package resolve-activity`, `pm resolve-activity`, `cmd package query-activities`;
  текущий Android-пользователь, не жёсткий `--user 0`), затем implicit launcher Intent и
  `monkey` (с сохранением/восстановлением автоповорота). Версия приложения и имя activity
  могут меняться без правки конфига.
- Детектор GATT устойчив к регистру/отступам заголовков и формулировке `Connections: N ...`;
  `screen_is_off` понимает `Awake/Asleep/Dozing/Dreaming/Quiescent/Sleepless` и legacy
  `mScreenOn=true/false`; `app_pid` имеет fallback по `/proc/*/cmdline`.

Если пакет отсутствует, фильтр невалиден или формат GATT не распознан, статус показывает
`connected=unknown`/`degraded=...`: nudge, временная локация и BT reset не выполняются.
Для `auto` при нескольких одновременно подключённых BLE-устройствах Health возможен выбор
не часов; в такой конфигурации обязателен явный MAC/список.

### Матрица проверки

| Конфигурация | Статус |
|---|---|
| Устройство X (Android 14, KSU Next, Health 15.1.4.340 → 17.0.11.310, suffix `xx:xx`) | Live v4.0.0–v4.2.1: revive ~77 с, экран не зажигался, 28 тиков/30 мин; WebUI/CLI ускорены в v4.1.0 и v4.2.0 (статус ~0.47 с); sandbox-тесты OK |
| Обновление Health (любая версия) | Launcher/activity, dataDir LSPatch и GATT/экран определяются динамически; после обновления перезапуск модуля не обязателен для следующей попытки |
| Другой полный MAC, список, auto, пустой MAC, name mismatch | Fixture-регрессии: OK; live при `connected=0` ложных срабатываний нет |
| Другой/отсутствующий пакет, отсутствующий GATT/Scanner, высокий Active Time | Fixture-регрессии: OK; missing APP проверен live |
| Auto при реально подключённых новых часах | **Нужна проверка при следующем подключении** |
| Другие версии Health/Android, Magisk и другие реализации KSU | **Не проверено**; предусмотрена safe degradation |
| Legacy PullPackageService/service action | **Не проверено на других версиях**; предпочтителен activity/launcher |

## Режимы

Команда `hwblekeep mode <m>` меняет только ключи режима, сохраняет остальные настройки
(APP/WATCH/ACTIVITY/расписания), создаёт резервную копию `config.conf.bak` и перезапускает
daemon; неверный режим конфиг не меняет. Фон в любом режиме запускает Health только при
выключенном экране.

- `eco` (по умолчанию, рекомендуется) — event-driven, запуск только в простое, без локации,
  BT reset, приоритетов и закрепления памяти.
- `minimal` — то же eco; разрешённый профиль для ручного `ENABLE_PROTECT=1` с `OOM_ADJ=200`
  (сам пресет защиту не включает).
- `balanced` — legacy-профиль для ручного/legacy-пути: `ENABLE_LOCATION=1`,
  `NUDGE_METHOD=activity`; фоновый idle-запуск не меняется и локацию не включает.
- `aggressive` — balanced + `ENABLE_BT_RESET=1` (BT reset после 20 мин без связи, cooldown
  30 мин) для ручного/legacy-пути; кнопка WebUI reconnect всегда выполняет безопасную
  попытку без локации и BT reset.

## Установка

```sh
su -c 'ksud module install /storage/emulated/0/Documents/hwblekeep/v4.2.1/hwblekeep-v4.2.1.zip'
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
scan/Active Time, masked MAC, Health version/activity, режим и активные флаги (location,
BT reset, protect, nudge), Bluetooth, последние события и статистику: idle revive
(успех/попытки, среднее время), ручные попытки, общие счётчики, причины неудач, отдельный
срез с текущей версии, доступность/время связи за загрузку. Записи статистики выполняются
атомарно только на переходах/попытках; хранятся последние 100 событий, не на каждый refresh.

Кнопки: start/stop/restart, selftest, безопасный reconnect (до 20 с, location/BT reset
выключены), mode и подтверждаемый сброс статистики. Режимы в UI: рекомендуемый Eco и
дополнительные legacy-профили; применение меняет только параметры режима и сохраняет
остальные настройки. Backend имеет строгий whitelist и timeouts. В обычном браузере
live-данные/управление недоступны без KSU root bridge; это отображается отдельным notice.
Полные логи и секреты интерфейс не показывает. UI использует системную светлую/тёмную тему,
показывает компактный inline-прогресс/error/stale, не перекрывает экран при обновлении и
обновляется каждые 60 с при связи (15 с без связи), с паузой в фоне.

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
- Sandbox-тесты v4.0.1: `tests/test_regressions.sh`, `test_compat.sh`, `test_revive.sh`,
  `test_webui.sh`, `test_idle.sh`, `test_eco.sh`; `test_location_path.sh` — ручной legacy.
