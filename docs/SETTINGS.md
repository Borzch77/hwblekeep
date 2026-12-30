# Все параметры hwblekeep

Файл настроек: `/data/adb/hwblekeep/config.conf`. Он создаётся при первом запуске; при обновлении существующие значения сохраняются, новые ключи добавляются автоматически. После правки выполните:

```sh
su -c 'sh /data/adb/modules/hwblekeep/bin/hwblekeep restart'
```

Часть ключей относится только к ручному переподключению (`check --force`, кнопка reconnect в WebUI) и к режимам `balanced`/`aggressive`; фоновый режим `eco` их не использует.

## Фоновый режим (eco)

| Параметр | Что делает | По умолчанию | Пример |
|---|---|---|---|
| `MODE` | Профиль: `eco`, `minimal`, `balanced`, `aggressive`. Команда `hwblekeep mode <m>` меняет только ключи режима, сохраняет остальные настройки и делает `config.conf.bak` | `eco` | `MODE=minimal` |
| `IDLE_HOLD` | Задержка после выключения экрана до первой попытки, с (не больше 60) | `60` | `IDLE_HOLD=30` |
| `IDLE_VERIFY` | Через сколько секунд после запуска проверить, что процесс Health жив | `15` | `IDLE_VERIFY=20` |
| `IDLE_GAP` | Пауза перед повтором, если первая попытка упала с ошибкой и кэш LSPatch перенесён | `5` | `IDLE_GAP=10` |
| `IDLE_RETRY_SCHEDULE` | Паузы после неудачных попыток, с; последнее значение повторяется (по умолчанию 15 мин, 30 мин, 1 ч, 2 ч) | `"900 1800 3600 7200"` | `"900 3600"` |
| `SCREEN_RECHECK` | Проверка состояния экрана, пока процесс мёртв и экран включён; работает только на прошивках, которые не присылают событий экрана | `120` | `SCREEN_RECHECK=60` |
| `ENABLE_REVIVE` | Разрешить фоновый перезапуск убитого Health | `1` | `ENABLE_REVIVE=0` |
| `ENABLE_TRIM` | Опционально просить систему освободить память Health (`am send-trim-memory`) при выключенном экране, зарядке и большом объёме памяти процесса | `0` | `ENABLE_TRIM=1` |
| `TRIM_INTERVAL` | Минимальный интервал между такими просьбами, с | `43200` | `TRIM_INTERVAL=21600` |
| `TRIM_RSS_KB` | Порог памяти процесса для trim, КБ | `180000` | `TRIM_RSS_KB=200000` |

## Память и системные разрешения

| Параметр | Что делает | По умолчанию | Пример |
|---|---|---|---|
| `ENABLE_PROTECT` | `1` — закрепить Health в памяти (меняет `oom_score_adj` и снимает заморозку). Увеличивает давление на память. Использовать только с `MODE=minimal` и `OOM_ADJ=200` | `0` | `ENABLE_PROTECT=0` |
| `OOM_ADJ` | Целевое значение `oom_score_adj` при `ENABLE_PROTECT=1` | `0` | `OOM_ADJ=200` |
| `ENABLE_APPOP` | `1` — добавить Health в исключения энергосбережения (deviceidle whitelist, appops, standby bucket) | `0` | `ENABLE_APPOP=0` |
| `ENABLE_PERMS` | `1` — выдать Health разрешение на фоновую геолокацию | `0` | `ENABLE_PERMS=0` |

## Ручное переподключение и legacy-параметры

| Параметр | Что делает | По умолчанию | Пример |
|---|---|---|---|
| `NUDGE_METHOD` | Способ ручного «толчка» Health: `none`, `activity`, `service`, `both`. В `eco` фон сам ничего не запускает | `none` | `NUDGE_METHOD=activity` |
| `ENABLE_NUDGE` | Главный выключатель ручного «толчка» | `1` | `ENABLE_NUDGE=1` |
| `NUDGE_SERVICE` | Явный service-компонент для `NUDGE_METHOD=service/both` | пусто | `NUDGE_SERVICE=...` |
| `NUDGE_ACTION` | Intent для service-толчка | `com.huawei.health.wear.golf.device_pull` | `NUDGE_ACTION=...` |
| `NUDGE_WAIT` | Ожидание связи после ручного толчка без геолокации, с | `90` | `NUDGE_WAIT=60` |
| `LOCATION_WAIT` | Ожидание связи после включения геолокации (ручной путь), с | `45` | `LOCATION_WAIT=30` |
| `LOCATION_GRACE` | Пауза перед возвратом геолокации после успеха, с | `5` | `LOCATION_GRACE=5` |
| `LOCATION_MODE` | Режим геолокации, который включает модуль | `2` | `LOCATION_MODE=3` |
| `ENABLE_LOCATION` | Разрешить включать геолокацию в ручном пути (`balanced`/`aggressive`); в `eco` не используется | `0` | `ENABLE_LOCATION=0` |
| `RETRY_SCHEDULE` | Расписание повторов для ручного пути (`check --force`), с; последнее значение повторяется | `"60 300 900 1800 3600"` | `"60 300"` |
| `INTERVAL` | Периодическая проверка из старых версий; фоновым режимом `eco` не используется | `0` | `INTERVAL=0` |
| `ENABLE_NOTIFY_WATCH` | Старый наблюдатель уведомлений; не используется, всегда работает единый наблюдатель событий | `0` | `ENABLE_NOTIFY_WATCH=0` |
| `NOTIFY_DEBOUNCE` | Склейка частых уведомлений, с (legacy) | `20` | `NOTIFY_DEBOUNCE=10` |
| `NOTIFY_IGNORE_PKGS` | Список пакетов, уведомления которых игнорировать (legacy) | `"com.huawei.health com.nb4a llc.itdev.incy anddea.youtube"` | `"com.nb4a"` |

## Bluetooth-сброс (только aggressive/ручной путь)

| Параметр | Что делает | По умолчанию | Пример |
|---|---|---|---|
| `ENABLE_BT_RESET` | Перезагружать Bluetooth, если связи нет дольше порога | `0` | `ENABLE_BT_RESET=1` |
| `BT_RESET_AFTER` | Через сколько секунд без связи делать сброс | `1200` | `BT_RESET_AFTER=1800` |
| `BT_RESET_COOLDOWN` | Минимальный интервал между сбросами, с | `1800` | `BT_RESET_COOLDOWN=3600` |

## Приложение, часы и прочее

| Параметр | Что делает | По умолчанию | Пример |
|---|---|---|---|
| `APP` | Пакет приложения Health; `auto` — установленный `com.huawei.health` или `com.hihonor.health` | `com.huawei.health` | `APP=auto` |
| `ACTIVITY` | Экран запуска Health; `auto` — определяется при каждой попытке | `auto` | `ACTIVITY=auto` |
| `WATCH_ADDR` | Какие часы считать своими: `auto`/пусто — любые реальные в активном подключении; MAC полностью или суффикс (`:`/`-`/без разделителей) или список через запятую/пробел | `auto` | `WATCH_ADDR="11:22:33:44:55:66,aa:bb:cc:dd:ee:ff"` |
| `WATCH_NAME` | Необязательный фильтр по имени часов (если прошивка выводит имя в том же блоке) | пусто | `WATCH_NAME="Watch"` |
| `LOG` | Писать лог в `/data/adb/hwblekeep/log` | `1` | `LOG=0` |

## Служебные переменные окружения

Используются для отладки и тестов, в `config.conf` их задавать не обязательно: `HW_STATE` (папка состояния), `HW_MANUAL` (`1` — разрешить ручной путь), `HW_ENABLE_LOCATION`, `HW_ENABLE_BT_RESET`, `HW_WATCH_ADDR`, `HW_WATCH_NAME`, `HW_APP`, `HW_ACTIVITY`, `HW_USER` и `HW_*` для таймеров (см. `bin/lib.sh`).
