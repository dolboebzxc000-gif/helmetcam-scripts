# HELMETCAM-scripts

Скрипты для **[HELMETCAM](https://www.roblox.com/games/124079485347539)** (placeId `124079485347539`, universeId `10775238060`) на любом Roblox-экзекьютере с поддержкой Luau и `Drawing`: Real, Synapse, Wave, Fluxus и прочее.

Два независимых скрипта. Ищи по коду `RocoreRuntime`, если игра переехала — вероятно, придётся поправить пути, но архитектура та же.

---

## `scripts/helmcam-silent.luau` — silent aim

Стреляет в голову, независимо от того, куда смотрит камера. Чисто silent: направление подменяется в момент рождения пули, поворот камеры и модель оружия не трогаются.

**Как работает.** В игре есть `ReplicatedStorage.RocoreRuntime.Systems.WeaponSystem.WeaponControlServiceClient`. Именно его `muzzleCFrame(session)` отдаёт точку и направление выстрела. Скрипт его хукает и возвращает `CFrame.lookAt(cf.Position, aimPoint)`. Сервер видит только итоговое направление — камера остаётся там, где ты её оставил.

Дополнительно режет разброс (`Ballistics.spread` → `cf.LookVector`) и отдачу (`ViewmodelServiceClient.kick` → пусто). Предсказание движения цели считается по реальным константам игры:

```
travel     = (distance * WeaponConfig.studsPerMetre) / session.profile.muzzleVelocity
aimPoint   = part.Position + part.AssemblyLinearVelocity * travel + gravity * 0.5 * travel^2
```

`WeaponConfig.studsPerMetre = 3.5`, `gravity() = Vector3(0, -34.335, 0)`, `muzzleVelocity ≈ 900` для AK-74.

**Настройки** — `getgenv().HelmetSilent`, меняются на ходу:

| Поле | По умолчанию | Что делает |
|---|---|---|
| `Enabled` | `true` | общий выключатель |
| `Silent` | `true` | подменять направление пули (камера не двигается) |
| `HeadOnly` | `true` | цель — только голова, тело не рассматривается |
| `HeadChance` | `100` | % хедшотов (если `HeadOnly = false`) |
| `Fov` | `300` | радиус поиска цели в пикселях от центра экрана |
| `HitParts` | `{ "Head" }` | какие части тела считаются целью |
| `MaxDist` | `1000` | максимум дистанции, studs |
| `TeamCheck` | `true` | не стрелять в своих |
| `VisibleOnly` | `true` | только видимые цели (raycast) |
| `Prediction` | `true` | предсказание движения |
| `NoSpread` | `true` | срезать разброс |
| `NoRecoil` | `true` | срезать отдачу |
| `Wallbang` | `false` | стрелять сквозь стены |
| `AutoReload` | `true` | перезарядка сама |
| `ToggleKey` / `UnloadKey` | `F2` / `F3` | вкл/выкл, полная выгрузка |

**F4** — дамп всех модулей `Control`/`Ballistics`/`WeaponConfig`/`View` в консоль. Полезно, если игра обновилась и что-то отвалилось.

---

## `scripts/helmcam-esp.luau` — ESP

Бокс вокруг противника, ник, дистанция, хп-бар.

**Тимчек** — через `Player.Team` (`ALPHA` / `BRAVO`), это серверный признак. Если своей команды нет (голосование, загрузка раунда) — рисует всех, иначе ESP был бы мёртвым в межраундовье.

Габариты берутся с `Character:GetBoundingBox()`, а не с `Head` — у головы слишком маленький габарит, на дальней дистанции бокс схлопывается в пару пикселей.

**Настройки** — `getgenv().HelmetEsp`:

| Поле | По умолчанию | Что делает |
|---|---|---|
| `Enabled` | `true` | вкл/выкл |
| `TeamCheck` | `true` | рисовать только врагов |
| `MaxDist` | `3000` | studs |
| `BoxW` | `0.62` | ширина бокса как доля высоты |
| `Color` / `ColorTeamless` | красный / серый | цвет рамки |
| `HpColor` | зелёный | цвет хп-бара |
| `ShowHp` / `ShowName` / `ShowDist` | `true` | что рисовать |
| `ToggleKey` / `UnloadKey` | `F5` / `F6` | вкл/выкл, выгрузка |

---

## Установка

1. Открой экзекьютор, подключись к Roblox, зайди в HELMETCAM.
2. Скопируй содержимое нужного `.luau` файла и выполни.
3. Для Real: положи файл в `%LOCALAPPDATA%\Real\scripts\MCP\` и подгрузи через live-reload — так работает горячая перезагрузка без стека старых хуков.

Оба скрипта держат себя в `getgenv()` и умеют полностью выгружаться (снять хуки, удалить `Drawing`-объекты). Повторный запуск без выгрузки оставит два экземпляра.

---

## Украл идею? Нет, делись

Пиши в issues, если игра обновилась и скрипт отвалился — приложи вывод F4 (silent) или консоль.

## Лицензия

MIT. Делай что хочешь, только не продавай как свой плагин.
