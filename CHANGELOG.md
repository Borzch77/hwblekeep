# Changelog

## v4.2.1 (versionCode 14, 2026-12-29)
- **Автор модуля**: `author=local` → `author=Borzch77` в `module.prop` (метаданные модуля;
  код, конфиг и поведение не изменялись).
- **Доки**: `src/README.md` (раздел 4.2.1, путь установки v4.2.1), `README.md`,
  `docs/PROJECT.md`.

## v4.2.0 (versionCode 13, 2026-12-26)
- **CPU WebUI**: горячий JSON-вывод `webui.sh` переведён с внешнего `printf` (в mksh это
  toybox-процесс на каждый вызов, ~160 на запрос) на shell builtins `echo -n -E`; статус
  WebUI ускорен с ~2.5–4.5 с до ~0.45–0.5 с, лишние процессы не остаются.
- **CPU daemon**: после первого `screen_toggled` (маркер `screen_events_seen`) при мёртвом
  процессе и включённом экране daemon ждёт событие одним `sleep 86400` — без периодического
  `dumpsys power` каждые 120 с; страховочный `SCREEN_RECHECK` работает только на ROM без
  событий экрана.
- **Тесты**: webui 16/16 (запрет внешнего `printf`/`awk` в backend), eco 22/22 (ожидание по
  событию без power-дампа); обезличен суффикс устройства в пользовательском README.

## v4.1.0 (versionCode 12, 2026-12-25)
- **Скорость WebUI/CLI**: статус использует один снимок `dumpsys bluetooth_manager` и один
  awk-проход (`bt_summary_file`) для GATT-связи, сканера, scan info, Classic BT и последнего
  события; метаданные пакета (версия Health, activity) кэшируются в `package.meta` до 15 мин
  и перечитываются при смене APK/настройки; `daemon_pid`/`watch_pid`/проверка cmdline
  переведены на shell builtins без `timeout/cat/tr/grep`; CLI `status` больше не запускает
  `dumpsys` по несколько раз.
- **WebUI без блокирующего overlay**: обычное обновление и действия показывают компактную
  inline-строку прогресса с таймером; старые данные остаются видимыми, экран не перекрывается.
- **Статистика**: успешный reconnect/eco-revive теперь переводит учёт в `connected`
  (исправлен недосчёт времени связи/доступности); раздельно считаются idle revive и ручные
  попытки, среднее время revive, причины неудач (launch/crash/no_link/link_lost/other),
  незавершённые попытки; добавлен отдельный срез «с текущей версии»; кольцо событий увеличено
  до 100 записей.
- **Режимы**: UI показывает рекомендуемый `eco` и дополнительные legacy-профили; применение
  режима меняет только ключи режима, сохраняя APP/WATCH/ACTIVITY/расписания, и копирует
  прежний конфиг в `config.conf.bak`; WebUI поддерживает применение `eco`.
- **Тесты**: добавлены проверки кэша пакетных метаданных, combined BT parser, учёта
  connected/idle/manual/reasons/version-baseline, ротации 100 событий и сохранения настроек
  при смене режима. WebUI-тест 15/15, compat 31/31, regressions 14/14, revive 14/14, idle 3/3, eco 21/21; live `hwblekeep test` 15/15.
- **Live**: установлено поверх без перезагрузки, запущено.
- **GitHub**: опубликовано — https://github.com/Borzch77/hwblekeep/releases/tag/v4.1.0
  (zip-ассет sha256 `1a0430af14df0f531624a4f2dcb42c260a24f3fd72271f80fef500aa9f076895`, main = v4.1.0/12).

## v4.0.1 (versionCode 11, 2026-12-25)
- **Универсальность (любые версии Health/часов, Android/ROM)**:
  - launcher-компонент разрешается при каждой попытке (`cmd package resolve-activity` →
    `pm resolve-activity` → `cmd package query-activities`, текущий Android-пользователь
    вместо жёсткого `--user 0`; ошибки `am` обрабатываются строже);
  - `APP=auto` поддержан (установленный `com.huawei.health` / `com.hihonor.health`);
  - `app_pid` имеет fallback по `/proc/*/cmdline`;
  - детектор GATT/сканеров терпим к регистру/отступам заголовков, формулировке
    `Connections: N ...`; `WATCH_ADDR` принимает MAC с `:`/`-`/без разделителей и суффиксы;
  - `screen_is_off` понимает `Awake/Asleep/Dozing/Dreaming/Quiescent/Sleepless` и
    `mScreenOn=true/false`;
  - LSPatch-кэш ищется по `dataDir` из PackageManager и путям текущего/основного пользователя;
  - `event-watch.sh` ловит основной процесс при разных разделителях события.
- **Статус связи**: активное GATT-соединение пакета считается подключением, даже если
  основной процесс Health убит Android (LOW_MEMORY), а BLE-связь держит служебный процесс
  (`:PhoneService`). Раньше `connection_state` возвращал 0 при мёртвом main pid.
- **WebUI исправлен**: снимки `dumpsys bluetooth_manager`/`package` сохраняются в файлы и
  читаются из них (на Android вывод >128 КБ падал в `/system/bin/printf: Argument list too
  long`, из-за чего UI показывал `connected=unknown`, `scan_state=unsupported`,
  `app_version=unknown`, `bluetooth_state=unknown`); убрана устаревшая заглушка `3.0.2`.
- Тесты: compat 31/31, revive 14/14, webui 12/12, regressions 13/13, idle 3/3, eco 21/21.
- Live: синхронизировано на устройство; WebUI отдаёт `connected=1`, Health `17.0.11.310`,
  `scan_state=active`, `bluetooth_state=STATE_CONNECTED` без ошибок.

## v4.0.0 (versionCode 10, 2026-12-24)
- **Event-driven eco state machine** (`MODE=eco` по умолчанию): состояния
  `alive/dead_pending/idle_armed/attempting/verifying` + backoff-счётчик. Пока основной процесс
  `com.huawei.health` жив (`alive`) — никаких nudge/activity/периодических `dumpsys`.
- **Запрет запуска при включённом экране**: при `screen on` или неизвестном состоянии экрана
  попытка не выполняется (переход `dead_pending`); простой при активном пользователе не ограничен.
  Отсчёт 5 минут начинается с момента выключения экрана: `IDLE_HOLD=60` (кап 60 с), одна попытка,
  проверка PID через `IDLE_VERIFY=15` с (без dumpsys BT). Вторая попытка в пределах 5 мин —
  только если первая упала с crash и перенесён LSPatch-кэш (`IDLE_GAP=5` с).
- **Backoff** после неудач: 15 мин → 30 мин → 1 ч → 2 ч (кап, последнее значение повторяется,
  `IDLE_RETRY_SCHEDULE="900 1800 3600 7200"`); успех сбрасывает backoff. При включённом экране
  таймер откладывается до выключения; при редком ROM без события экрана — safety-проверка
  `SCREEN_RECHECK=120` только пока процесс мёртв и экран включён.
- **Один watcher событий** `bin/event-watch.sh`: `logcat -b events -v brief -s am_proc_died
  am_kill am_proc_start screen_toggled am_crash` с C-фильтром по тегам, разбор только shell
  builtins (без awk, spawn на чужие события и dumpsys). Учитывается только основной процесс
  `,com.huawei.health,` (не `:PhoneService`/`:DaemonService`); события пишутся в marker-файлы
  состояния, watcher будит `sleep` daemon через builtins. При выходе logcat — пауза 10 с.
- **Удалён notification-first цикл**: удалены `notify-watch.sh`/`notify-trigger.sh`, убраны
  периодический `INTERVAL`-цикл с `dumpsys bluetooth_manager`, `wait_connected` (5-с опрос) и
  wake-lock попыток из фонового daemon. `ENABLE_NOTIFY_WATCH=0`, `ENABLE_LOCATION=0`,
  `NUDGE_METHOD=none`, `ENABLE_BT_RESET=0`, `INTERVAL=0` по умолчанию.
- **Память**: `ENABLE_PROTECT=0` по умолчанию (oom_score_adj не меняется, cgroup не
  размораживается). `ENABLE_PROTECT=1` закрепляет процесс в памяти — использовать только с
  `MODE=minimal` и `OOM_ADJ=200` (не 0), иначе растёт давление на память. Опциональный
  `ENABLE_TRIM=0`: при выключенном экране, зарядке и RSS ≥ `TRIM_RSS_KB=180000` кБ раз в
  `TRIM_INTERVAL=43200` с (12 ч) — один `am send-trim-memory <pid> COMPLETE`, без убийства.
- **LSPatch-кэш**: один перенос `/data/user/0/<APP>/cache/lspatch` в
  `/data/local/tmp/hwblekeep-lspatch-backup-*` при crash после запуска (cooldown 6 ч, только при
  мёртвом процессе, данные приложения не трогаются); серия быстрых повторов исключена (один
  запуск под eval-lock, проверка PID).
- **Режимы**: `eco` (по умолчанию), `minimal`, `balanced`, `aggressive`; `mode <m>` перезаписывает
  конфиг пресетом, неверный режим конфиг не меняет. Миграция `.migrated_v400` переводит
  нетронутый `balanced`+`ENABLE_NOTIFY_WATCH=1` на eco-дефолты.
- **Ручной путь сохранён**: `hwblekeep check --force` / `nudge` / WebUI reconnect по явной
  команде пользователя (WebUI reconnect — без location/BT reset, ожидание 20 с); временная
  локация осталась только в ручном legacy-пути (`ENABLE_LOCATION=1`).
- Статус/WebUI показывают `eco_state`, `screen_on`, `next_idle_in`, попытки/backoff, trim;
  selftest проверяет eco-backoff, screen-детектор и event-watcher.
- Публикация: GitHub Release v4.0.0 (zip-ассет, SHA256) и обновление файлов репозитория.
- Live-проверка (экран выключен, `kill -9` основного процесса Health): revive=1, простой
  77 с (≤5 мин), экран не зажигался, top activity после revive не Health; CPU
  daemon+watcher 0.28 с за 30 мин, новых попыток за период 0, notify_watch=0.

## v3.0.2 (versionCode 9, 2026-12-24)
- Исправлено: fallback-запуск Huawei Health через `monkey` менял системную фиксацию
  автоповорота (`monkey` сам включает `accelerometer_rotation=1`), из-за чего при
  автозапуске Health сбивалась настройка автоповорота. Теперь перед `monkey` снимаются
  `accelerometer_rotation` и `user_rotation`, после запуска исходные значения
  восстанавливаются (только если изменились); в лог пишется
  `monkey: auto-rotate settings restored (...)`. Если автоповорот был включён — остаётся
  включённым. Тест `tests/test_revive.sh` дополнен (12/12).
- Публикация: GitHub Release v3.0.2 (zip-ассет, SHA256) и обновление файлов репозитория.

## v3.0.1 (versionCode 8, 2026-12-23)
- Исправлен автозапуск Huawei Health при мёртвом основном процессе: launcher-компонент
  разрешается через `cmd package resolve-activity` и запускается явно
  (`am start --user 0 -n <component> --activity-single-top`), с fallback на implicit
  launcher Intent и `monkey`. Ошибка в выводе `am` при exit code 0 теперь распознаётся.
- Успех revive проверяется по фактическому появлению PID и его стабильности, а не по exit
  code; на попытку приходится до 3 циклов запуска. В лог пишется компактный итог
  `revive: started|failed`.
- Если процесс после запуска падает, а `/data/user/0/<APP>/cache/lspatch` существует,
  кэш LSPatch один раз перемещается в резерв `/data/local/tmp/hwblekeep-lspatch-backup-*`
  (cooldown 6 ч, данные приложения не трогаются), затем выполняется один повторный запуск.
- Добавлены sandbox-тесты `tests/test_revive.sh` (11/11); существующие проверки сохранены:
  regressions 9/9, compat 21/21, WebUI 11/11, idle 3/3, live selftest 13/13.
- Политика `RETRY_SCHEDULE`, временной локации и BT reset не изменялись.

## v3.0.0 (versionCode 7, 2026-12-21)
- Мажорный релиз под Android 14 / KernelSU Next: notification-first reconnect, универсальный
  детектор активного BLE GATT, PackageManager states и безопасная остановка.
- Снижена фоновая активность: проверка при связи раз в 30 минут, WebUI останавливает таймеры
  в фоне и использует обновление раз в 60 с (15 с без связи), статус читает системные данные
  одним снимком и не изменяет статистику.
- Идемпотентный запуск daemon/watcher, уменьшено число обращений к PackageManager и служебных
  записей; watcher уведомлений работает без отдельного `awk`, wake-lock watchdog привязан к PID.
- WebUI с управлением службой/reconnect/режимом/статистикой, маскировкой MAC и read-only KSU Action.
- Сохранены `RETRY_SCHEDULE`, временная локация только при зависшем скане и BT reset по правилам.
- Проверки: selftest 13/13; регрессии 9/9, 21/21, 11/11 и idle 3/3.

## v2.1.1 (versionCode 6, 2026-12-21)
- Проверка при активном соединении выполняется раз в 1800 с; только legacy default 600 мигрирует,
  расписание reconnect и политика временной локации не изменены.
- WebUI прекращает таймеры при hidden/blur/pagehide; интервал обновления 60 с при связи и 15 с
  без связи. Backend повторно использует единые snapshots Bluetooth/package, статистика в steady
  connected не перечитывается и не перезаписывается.
- Повторный `start` не перезапускает исправные daemon/watcher; watcher уведомлений работает без
  отдельного `awk`-процесса, daemon сокращает обращения к PackageManager и служебные записи.
- Watchdog попытки освобождает wake lock по PID владельца; добавлен `tests/test_idle.sh` (3/3).

## v2.1.0 (versionCode 5, 2026-12-21)
- Исправлен ложный `app unavailable` после reboot: `pm path` получает retry при transient
  ошибке PackageManager, а положительный installed cache сохраняется между запусками.
- Различаются `installed`, `missing`, `unknown` (PackageManager unavailable). Установленный,
  но не запущенный Health доступен для штатного revive; stopped process не равен missing package.
- CLI/WebUI показывают `pm_state`; stale app-degraded очищается после успешной проверки,
  а независимые реальные ошибки GATT/Bluetooth сохраняются.
- Исправлен ложный `connected=0` при активном GATT: `AdapterProperties.ConnectionState:
  STATE_DISCONNECTED` больше не перекрывает `GATT Client Map Connections:1` с MAC часов.
  Это устраняло реальную проблему «часы не подключены» в v2.0 и вызывало лишние нуджи.
- Остановка больше не зависает на чтении `/proc/<pid>/cmdline`: все проверки cmdline идут
  через `proc_cmdline_has` с тайм-аутом 1 с (stop и daemon shutdown).
- Включает test-изменения universal MAC/APP, быстрый KSU Action, WebUI dashboard и атомарную
  переходную статистику. Добавлены 6 regressions (PM/degraded + active GATT; compat итог 21/21).
- WebUI: экран ожидания при открытии и долгих командах (selftest/reconnect/restart) с таймером;
  анимация принудительно отрисовывается до запуска KSU exec (`nextPaint`), поэтому появляется
  сразу без паузы. Управление разделено на группы «Служба», «Восстановление связи», «Режим»,
  «Статистика», понятные подписи и пояснения (nudge, reconnect, BT reset). Статус часов отделён
  от Classic Bluetooth: `STATE_DISCONNECTED` адаптера поясняется и не путается с BLE GATT.
  Последние события свёрнуты по умолчанию, добавлена справка по терминам.
- Локальный minor release по явному запросу; GitHub не изменялся.

## v2.0.0 (versionCode 4, 2026-12-21)
- Безопасное завершение: daemon и notification trigger получили trap для восстановления
  временной локации и освобождения wake lock; `stop` дополнительно восстанавливает состояние
  после KILL и завершает связанный `sleep`.
- Безопасный uninstall: остановка daemon/watcher/всех trigger, восстановление локации,
  проверка PID по cmdline перед сигналом; устаревший PID не используется для kill.
- Неверный `hwblekeep mode` отклоняется до перезаписи пользовательского конфига.
- `last_bt_reset_up` сбрасывается при boot, чтобы uptime прошлой загрузки не блокировал BT reset.
- Пользовательская документация переведена на полный путь к CLI; глобальной команды в PATH нет.
- Добавлен `tests/test_regressions.sh`: 9 изолированных проверок без реальных BT/location.
- Restart race устранён: завершающийся старый daemon/watcher не удаляет PID-файл нового процесса.
- Релизная версия обновлена до 2.0.0 (versionCode 4); v1.2.0 сохранена отдельно без изменений.

## v1.2.0 (versionCode 3, 2026-12-21)
- Режим notification-first: связь удерживается постоянно, без постоянных поблажек
  (`oom_score_adj=0`, разморозка, `deviceidle whitelist`, standby bucket, appops,
  фоновая локация). При обновлении старые поблажки снимаются один раз.
- Пока связь есть — только редкая проверка раз в 10 мин (`INTERVAL=600`).
- Событийный watcher `logcat -b events -s notification_enqueue`: блокирующее чтение,
  фильтр служебных/fgs/ongoing/group-summary уведомлений и шумных пакетов.
- Реальное уведомление при обрыве запускает немедленную попытку переподключения,
  без привязки к зарядке/экрану; всплеск склеивается (`NOTIFY_DEBOUNCE=20`).
- Расписание попыток без фиксированного бэкоффа: `60 300 900 1800 3600` (последнее
  повторяется); уведомление сбрасывает паузу. Демон просыпается по ближайшему сроку.
- Временная локация: только при зависшем скане, `location_mode=2` на 45 с, возврат
  через 5 с после успеха; при неудаче сразу.
- Короткий wake lock на время попытки (`hwblekeep-attempt-<pid>`, watchdog 200 с),
  чтобы deep sleep не растягивал таймауты: переподключение по уведомлению ~11 с.
- Таймеры по `/proc/uptime`; восстановление локации после аварийного завершения попытки.
- Самотест обновлён под новые ключи, расписание и watcher.

## v1.1.0 (versionCode 2, 2026-12-20)
- Новый алгоритм переподключения: попытка через 10 мин после обрыва, затем каждые 10 мин
  бессрочно; после 48 ч без часов — раз в 30 мин.
- Сначала нудж `MainActivity` без изменения локации.
- Локация включается только если приложение реально сканировало, скан завис
  (`Suspended Time ≥ 90%` длительности, `Active Time < 10%`), а локация выключена.
- После успеха/неудачи локация возвращается в `0`, если её включал модуль; чужие
  изменения режима не трогаются. При уже включённой локации модуль её не меняет.
- Определение связи: живой основной процесс + `GATT Client Map` (адрес часов) +
  адаптер не `STATE_DISCONNECTED`; `Connection Events` больше не основной источник.
- Таймеры на монотонном `/proc/uptime`; восстановление после перезагрузки и после
  аварийного завершения посреди попытки (`attempt_pid`/`attempt_boot`).
- Миграция конфига: новые ключи добавляются, значения пользователя сохраняются.
- Режимы: `minimal` (без локации), `balanced` (временная локация), `aggressive` (+ BT reset).
- Самотест: 12 проверок; `SUMMARY pass=12 fail=0`.

## v1.0.0 (versionCode 1, 2026-12-20)
- Первая версия: protect (oom/freeze), appops/perms, лёгкий poll раз в 180 с,
  `ENABLE_LOCATION=1` (включала локацию при обрыве), нудж/revive `MainActivity`,
  опциональный BT reset.
- Опубликована на GitHub: https://github.com/Borzch77/hwblekeep/releases/tag/v1.0.0
