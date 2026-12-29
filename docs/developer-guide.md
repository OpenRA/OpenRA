# Developer guide

A pointer index for finding the right place to implement a feature —
before writing new code. Most behaviour already exists somewhere in
the bundled mods; reusing or combining it avoids redundant
implementations and unnecessary PRs. Full trait and Lua references:
<https://docs.openra.net>.

## 1. Repository & Assembly Boundaries

- `OpenRA.Game` — core engine: rendering, networking, lockstep sync,
  world/actor types, generic trait interfaces.
- `OpenRA.Mods.Common` — shared RTS logic used by every mod: traits,
  activities, bot modules, widgets/chrome logic (`OpenRA.Mods.Common/Widgets/Logic/`),
  Lua globals and actor properties.
- Series/mod assemblies: `OpenRA.Mods.Cnc` covers the Command & Conquer
  series (`cnc`, `ra`, `ts`), and `OpenRA.Mods.D2k` covers Dune 2000
  (`d2k`, which also loads `OpenRA.Mods.Cnc.dll`). Check `Assemblies:`
  in `mods/<mod>/mod.yaml` to see which assemblies a mod loads.

Rule: before reusing a trait from another mod, check your target mod's
`mods/<mod>/mod.yaml` `Assemblies:`. Put reusable engine/mod logic in
`OpenRA.Mods.Common`; do not copy it into a series or mod-specific
assembly.

## 2. YAML, Scripting & Cross-Mod Feature Discovery

Where does a change belong?

| Change | Layer |
| --- | --- |
| Alter existing unit behaviour | YAML (`mods/*/rules/`) |
| Conditional behaviour, upgrades | Traits & conditions in YAML |
| Mission-specific events | Lua (`mods/*/maps/<map>/*.lua`; shared helpers in `mods/*/scripts/`) |
| Reusable game mechanic | C# traits & activities |
| User interface | Chrome YAML (`mods/common/chrome/`, `mods/*/chrome/`) & `ChromeLogic` |
| Engine-wide functionality | `OpenRA.Game` |

Before writing new C# code:

1. Search the desired behaviour across all bundled mods
   (`mods/*/rules/`, `mods/*/weapons/`, `mods/*/sequences/`,
   `mods/*/fluent/`).
2. Inspect the matching actor and its traits (`git grep`).
3. Read the trait definition in *all* mod assemblies
   (`OpenRA.Mods.*/Traits/`, not only `OpenRA.Mods.Common/Traits/`) —
   e.g. `PortableChrono`, `Chronoshiftable` and `ChronoshiftPower`
   live in `OpenRA.Mods.Cnc/Traits/` — and check <https://docs.openra.net>.
4. Only then write new C#. If existing traits or condition
   combinations cover the behaviour, use them.

Inheritance traps: templates in `mods/*/rules/defaults.yaml`,
`Inherits:` / `Inherits@suffix:`, `-Trait:` removes an inherited
trait, `Trait@suffix:` adds a variant instance. Files merge in
`mod.yaml` `Rules:` order; a map's `rules.yaml` merges after the
mod rules and can override them.

Before introducing a new implementation, be prepared to explain:

- Which existing implementations were investigated?
- Why are existing traits or conditions insufficient?
- Why does the change belong in this assembly or scripting layer?
- How was the behaviour verified?

## 3. C# Entry Points & Key Invariants

- Trait lifecycle & interfaces: `OpenRA.Game/Traits/TraitsInterfaces.cs`
  (`ITick`, `INotifyCreated`, `IWorldLoaded`, `Requires<T>`,
  `NotBefore<T>`); conditional traits derive from
  `OpenRA.Mods.Common/Traits/Conditions/ConditionalTrait.cs`
  (`ConditionalTrait<T>`).
- Orders vs. activities: synchronised player/bot commands go through
  `IIssueOrder` / `IResolveOrder` (`OpenRA.Game/Traits/TraitsInterfaces.cs`);
  multi-tick actor behaviour belongs in
  `OpenRA.Game/Activities/Activity.cs`.
- Determinism & lockstep sync: mark synced state with `ISync` and
  `[VerifySync]` in `OpenRA.Game/Sync.cs` (there is no `[Sync]`
  attribute). Use integer world types (`WDist`, `WPos`, `CPos`,
  `WAngle` in `OpenRA.Game/`) — no `float`/`double` in synchronised
  game logic. Use `World.SharedRandom` (`OpenRA.Game/World.cs`) for
  game state, never `System.Random`, `World.LocalRandom`, or
  `Game.CosmeticRandom`, and keep iteration order deterministic.
- Timers: `Game.RunAfterDelay` is wall-clock, not deterministic —
  use tick-based logic (`ITick`) for timed game mechanics.
  `World.AddFrameEndTask` only defers work to frame end; it is not a
  general substitute for timed mechanics.
- Scripting (Lua): `OpenRA.Game/Scripting/ScriptContext.cs`,
  globals in `OpenRA.Mods.Common/Scripting/Global/`, actor and player
  properties in `OpenRA.Mods.*/Scripting/Properties/`.

## 4. Canonical Pattern Pointers

| Gameplay behaviour | Search terms | Canonical example (verified) | Avoid confusing with |
| --- | --- | --- | --- |
| Deploy in place, then fire (same actor) | `GrantConditionOnDeploy`, `RequiresCondition: deployed` | `ART2` in `mods/ts/rules/nod-vehicles.yaml`: `GrantConditionOnDeploy` grants `deployed`/`undeployed`; `AttackTurreted@deployed` and `Mobile` are gated on it | `MCV` in `mods/cnc/rules/vehicles.yaml`: `Transforms` replaces the actor |
| Gate behaviour on moving / not moving | `GrantConditionOnMovement`, `moving` | `DOGGIE` in `mods/ts/rules/critters.yaml`: `GrantConditionOnMovement` grants `moving`; `WithSpriteBody` requires `hidingplace && !moving && !attacking` | `GrantConditionOnDeploy` (deploy state, not movement state) |
| Unit teleports itself (chrono jump) | `PortableChrono` | `CTNK` in `mods/ra/rules/vehicles.yaml`: `PortableChrono` | `PDOX` in `mods/ra/rules/structures.yaml`: `ChronoshiftPower@chronoshift` is a building support power; `Chronoshiftable` (e.g. `mods/ra/rules/defaults.yaml`) marks a unit as a valid target |
| Weapon changes with rank/upgrade | `Armament@…`, `RequiresCondition: rank-elite` | `BIKE` in `mods/ts/rules/nod-vehicles.yaml`: `Armament@PRIMARY` requires `!rank-elite`, `Armament@ELITE` requires `rank-elite` | `AttackTurreted@deployed` (deploy-gated weapon, not rank-gated) |
| Replace actor / undeploy a building | `Transforms`, `IntoActor` | `MCV` in `mods/cnc/rules/vehicles.yaml`: `Transforms` into `FACT`; `FACT` in `mods/cnc/rules/structures.yaml`: `Transforms` back into `mcv`, gated on `factundeploy` | `GrantConditionOnDeploy` (actor stays the same) |
| Campaign/mission scripting & triggers | `Trigger.`, `Media.`, `Reinforcements.` | `mods/cnc/scripts/campaign.lua` and `mods/ra/scripts/campaign.lua`, backed by `TriggerGlobal`, `ReinforcementsGlobal`, `MediaGlobal`, `UtilsGlobal` in `OpenRA.Mods.Common/Scripting/Global/` | A new C# trait or YAML rule for one-off mission events |

## 5. Verification Commands

From the repository root (see `Makefile`):

- Build: `make all`, or `dotnet build -c Debug -nologo -warnaserror`
- YAML & Fluent lint: `make test`, or `./utility.sh <mod> --check-yaml`
- Code style & trait checks: `make check` (compiles with warnings as
  errors; runs `./utility.sh all --check-explicit-interfaces` and
  `./utility.sh all --check-conditional-trait-interface-overrides`)
- Unit tests: `make tests`, or
  `dotnet test OpenRA.Test/OpenRA.Test.csproj -c Debug --nologo`
- Lua syntax: `make check-scripts`

For the complete trait and Lua reference, see <https://docs.openra.net>.
