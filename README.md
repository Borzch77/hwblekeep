# hwblekeep

Лёгкий модуль KernelSU/Magisk для стабильного BLE-соединения Huawei Health с часами
(по умолчанию адрес `ba:56` / HUAWEI WATCH GT-A56).

## Что нашлось при диагностике (Android 14, Infinix X6710)

1. Уведомление в шторке — foreground-уведомление `DaemonService`, а не признак связи:
   оно остаётся, даже когда основной процесс `com.huawei.health` убит.
2. Основной процесс в фоне получает `oom_score_adj=700..915` и периодически
   убивается/засыпает. Демон при этом живёт, уведомление висит, BLE-связи нет.
3. Главная причина «не подключается»: при **выключенной геолокации** (`location_mode=0`)
   Android вешает BLE-сканы приложения (`Suspended Time ~15000ms, Active Time 1ms`,
   0 результатов). При включении локации скан сразу находит часы (1 result) и
   соединение поднимается за ~3-15 с без открытия приложения.
4. Запуск `MainActivity` форсирует переподключение за ~12 с даже в фоне.

## Стратегии

| Стратегия | Что делает | Стоимость |
|---|---|---|
| location | при обрыве включает геолокацию (`location_mode=3`), иначе BLE-скан приостановлен | 1 `settings get` раз в тик |
| protect | `oom_score_adj=0` основному процессу + разморозка cgroup | чтение/запись файла раз в тик |
| appops/perms | whitelist deviceidle, standby bucket, appops allow, `ACCESS_BACKGROUND_LOCATION` | один раз при старте |
| poll | раз в `INTERVAL` (180 с) один `dumpsys bluetooth_manager` | ~0.1 с CPU раз в 3 мин |
| revive/nudge | если процесс мёртв или связь не поднялась — `am start` MainActivity | с cooldown 900 с |
| bt_reset | если отключено дольше `BT_RESET_AFTER` — `svc bluetooth disable/enable` | только aggressive |

## Режимы (`hwblekeep mode ...`)

- `minimal` — location + protect + poll (без открытия UI и без BT reset).
- `balanced` (по умолчанию) — то же + revive/nudge (cooldown 15 мин).
- `aggressive` — balanced + BT reset через 20 мин без связи (cooldown 30 мин).

## Установка

```sh
# zip модуля установить через KernelSU/ksud, перезагрузить телефон
ksud module install hwblekeep-v1.0.0.zip
```

Конфиг (правится пользователем, переживает обновления):
`/data/adb/hwblekeep/config.conf`; лог: `/data/adb/hwblekeep/log`.
После правки: `hwblekeep restart`.

## Управление и тесты

```sh
hwblekeep status            # состояние
hwblekeep check --force     # один тик с игнором cooldown
hwblekeep test              # самопроверка (root, права, protect, daemon, лог)
hwblekeep test live         # + реальная проверка переподключения (до 40 с)
hwblekeep nudge             # принудительный reconnect-нудж
hwblekeep action            # то же, что кнопка Action в KSU
hwblekeep mode balanced
```

## Ограничения

- Модуль не создаёт соединение сам — он убирает причины, мешающие приложению
  сканировать и подключаться.
- `location` оставляет геолокацию включённой после срабатывания (не возвращает
  выключенное пользователем обратно). Отключается через `ENABLE_LOCATION=0`.
- `nudge/revive` использует запуск `MainActivity` (единственный проверенный способ
  переинициализации BLE в фоне); в balanced срабатывает редко благодаря protect+location.
