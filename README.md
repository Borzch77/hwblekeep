# hwblekeep 3.0.2

Root-модуль KernelSU/Magisk для поддержания BLE-соединения Huawei Health с часами.
Режим **notification-first**: связь поддерживается без постоянных Doze/appops-поблажек,
а принятое уведомление запускает переподключение при обрыве. Поддерживаются auto/list MAC
и безопасная деградация на неизвестных состояниях.

Версия 3.0.0 объединяет универсальный GATT-детектор, исправление PackageManager states и
оптимизацию фоновой активности. Активный GATT-блок `Connections:1` важнее классического
`AdapterProperties ConnectionState`; остановка не зависает на чтении `/proc/<pid>/cmdline`;
установленный, но ещё не запущенный Health не считается отсутствующим.

Версия 3.0.1 (патч): если основной процесс Health мёртв, revive разрешает launcher-компонент
через `cmd package resolve-activity` и запускает его явно (`am start -n ... --activity-single-top`)
с fallback на implicit Intent/`monkey`. Успех определяется по реальному PID, а не по exit code;
за попытку выполняется до 3 попыток. Если процесс падает сразу после запуска и существует кэш
`/data/user/0/<APP>/cache/lspatch`, он один раз перемещается в резерв `/data/local/tmp/` и
приложение запускается повторно; данные приложения не изменяются.

Версия 3.0.2 (патч): fallback-запуск через `monkey` больше не меняет системную настройку
автоповорота — перед запуском снимаются `accelerometer_rotation` и `user_rotation`, после
запуска исходные значения восстанавливаются (если `monkey` их изменил); при уже включённом
автоповороте он остаётся включённым.

Проверка при подключении выполняется раз в 30 минут. WebUI ставит обновление на паузу в фоне
и обновляется раз в 60 с при связи (15 с без связи), статус использует один снимок системных
данных и не записывает статистику при чтении. Повторный `start` идемпотентен, watcher работает
без промежуточного `awk`-процесса, wake watchdog завершается по PID владельца.

## Устройства и совместимость

Конфигурация находится в `/data/adb/hwblekeep/config.conf`; существующие значения при
обновлении сохраняются, новые ключи только добавляются.

- `WATCH_ADDR=auto` или пустое значение: принять реальный MAC из активного GATT-блока `APP`.
  Пустая подстрока сама по себе совпадение не даёт. Это удобно для одного часового устройства.
- Полный MAC или суффикс: `WATCH_ADDR=11:22:33:44:55:66` либо `WATCH_ADDR=55:66`.
- Несколько устройств: `WATCH_ADDR="11:22:33:44:55:66,aa:bb:cc:dd:ee:ff"` (пробелы тоже допустимы).
- `WATCH_NAME=""` — необязательный регистронезависимый фильтр имени, если имя присутствует
  в том же блоке `dumpsys`. Для нескольких устройств надёжнее явный список MAC.
- `APP` задаёт пакет. `ACTIVITY=auto` разрешает launcher-компонент (обычно `.MainActivity`)
  и запускает его явно; при ошибке используются implicit launcher Intent и `monkey`.
  Явный компонент в `ACTIVITY` также имеет fallback. Жёсткая привязка к `.MainActivity` не требуется.
- Для необязательного `NUDGE_METHOD=service/both`: `NUDGE_SERVICE` задаёт явный компонент,
  `NUDGE_ACTION` — Intent, который Android разрешает внутри `APP`. По умолчанию рекомендуется activity.

Если пакет отсутствует, фильтр невалиден или формат GATT не распознан, статус показывает
`connected=unknown`/`degraded=...`: nudge, временная локация и BT reset не выполняются.
Для `auto` при нескольких одновременно подключённых BLE-устройствах Health возможен выбор
не часов; в такой конфигурации обязателен явный MAC/список.

### Матрица проверки

| Конфигурация | Статус |
|---|---|
| Infinix X6710, Android 14, KSU Next, Health 15.1.4.340, текущий suffix `ba:56` | Live negative-path: OK; положительное reconnect-соединение ранее проверено на v1.2.0/v2.0.0 |
| Другой полный MAC, список, auto, пустой MAC, name mismatch | Fixture-регрессии: OK; live при `connected=0` ложных срабатываний нет |
| Другой/отсутствующий пакет, отсутствующий GATT/Scanner, высокий Active Time | Fixture-регрессии: OK; missing APP также проверен live |
| Auto при реально подключённых новых часах | **Нужна проверка при следующем подключении** |
| Другие версии Health/Android, Magisk и другие реализации KSU | **Не проверено**; предусмотрена safe degradation |
| Legacy PullPackageService/service action | **Не проверено на других версиях**; предпочтителен activity/launcher |

## Логика переподключения

1. **Связь есть** — только проверка раз в `INTERVAL=1800` с; постоянные поблажки не выдаются.
2. **Уведомление при обрыве** — нудж, ожидание до `NUDGE_WAIT=90` с без локации. Короткий
   wake lock не даёт deep sleep растянуть попытку; watchdog снимает его через 200 с.
3. Локация включается только при новых сканах, состоянии `suspended` и исходном `location_mode=0`.
   `Suspended Time ≥ 90%` и `Active Time < 10%` проверяются отдельно. После успеха/неудачи
   исходный режим восстанавливается; stop/TERM/uninstall также восстанавливают его.
4. Без уведомлений используется `RETRY_SCHEDULE` (`60 300 900 1800 3600`, последнее повторяется).
5. Daemon/watcher/trigger завершаются с проверкой PID; старый процесс не удаляет новый PID-файл.

## Режимы

- `minimal` — без временной локации и BT reset.
- `balanced` (по умолчанию) — временная локация только для зависшего скана.
- `aggressive` — balanced + BT reset после 20 мин без связи, cooldown 30 мин; не выполняется
  при отсутствующем приложении или неподдерживаемом детекторе.

Корректная команда `mode` перезаписывает конфиг шаблоном; неверный режим конфиг не меняет.

## Установка

```sh
su -c 'ksud module install /storage/emulated/0/Documents/hwblekeep/v3.0.2/hwblekeep-v3.0.2.zip'
su -c 'sh /data/adb/modules/hwblekeep/bin/hwblekeep restart'
```

ZIP v3.0.2 — патч: запуск Health через `monkey` не сбивает автоповорот; сохранены исправления v3.0.1 (явный launcher-компонент, проверка PID, ограниченный retry, безопасный резерв повреждённого LSPatch-кэша).
WebUI и исправлением PackageManager.
После установки через `modules_update` может потребоваться перезагрузка/live-sync. Лог:
`/data/adb/hwblekeep/log`. Глобальной команды `hwblekeep` нет — используйте полный путь.

## KSU WebUI

Открытие: **KernelSU Next → Модули → HwBleKeep → WebUI** (значок браузера на карточке модуля).
Файл интерфейса: `/data/adb/modules/hwblekeep/webroot/index.html`; внешние ресурсы/CDN не нужны.

Dashboard показывает connection/unknown, daemon/watcher PID+alive, scan/Active Time, masked MAC,
Health version/activity, mode/config, Bluetooth/location, последние reconnect/nudge/BT reset,
события и статистику disconnect/attempt/success/fail. Availability относится только к текущей
загрузке; scan count — текущий счётчик Health/Bluetooth. Начало статистики/reset указано в UI.
Записи выполняются атомарно только на переходах/попытках, хранятся 20 событий, не на каждый refresh.

Кнопки: start/stop/restart, selftest, безопасный reconnect (до 20 с, location/BT reset выключены),
mode и подтверждаемый сброс статистики. Backend имеет строгий whitelist и timeouts. В обычном
браузере live-данные/управление недоступны без KSU root bridge; это отображается отдельным notice.
Полные логи и секреты интерфейс не показывает. UI использует системную светлую/тёмную тему,
показывает loading/error/stale и обновляется каждые 60 с при связи (15 с без связи).

## Управление и проверки

```sh
su -c 'sh /data/adb/modules/hwblekeep/bin/hwblekeep status'
su -c 'sh /data/adb/modules/hwblekeep/bin/hwblekeep check --force'
su -c 'sh /data/adb/modules/hwblekeep/bin/hwblekeep test'
su -c 'sh /data/adb/modules/hwblekeep/bin/hwblekeep mode balanced'
su -c 'sh /data/adb/modules/hwblekeep/bin/hwblekeep stop'
su -c 'sh /data/adb/modules/hwblekeep/bin/hwblekeep start'
```

Кнопка **KSU Action** и прямой `/data/adb/modules/hwblekeep/action.sh` выводят быстрый
read-only статус и завершаются; forced reconnect они не запускают. Для этого используйте
`check --force` отдельно. `test live` может временно включить локацию и запускается только
при необходимости.

## Ограничения

- Первое уведомление в момент обрыва может не попасть на часы.
- Модуль не создаёт соединение сам, а помогает Health выполнить сканирование/подключение.
- Activity может кратко появиться на экране; при временной локации другие приложения могут её использовать.
- Другие прошивки могут иначе оформлять `dumpsys bluetooth_manager`; неизвестный формат приводит
  к безопасной паузе, а не к kill/reset.
- Отсутствие reconnect, когда часы выключены или далеко, не является ошибкой keepalive.
