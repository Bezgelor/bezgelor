# Paths

[Index](../index.md) · [README](../README.md) · [Structures](../structs.md) · [Layout notes](../layout-notes.md)

61 messages. Field tables list fields in wire order; see the [README](../README.md#reading-the-tables) for notation.

| ID | Name | Dir | Items | Confidence |
|---|---|---|---|---|
| 0x0099 | [ClientCastPathExplorerSearching](#0x0099) | C→S | 3 | emulator-verified |
| 0x00f0 | [ClientPathScientistDismissScanbot](#0x00f0) | C→S | 0 | emulator-verified |
| 0x00f3 | [ClientPathExplorerProgressReport](#0x00f3) | C→S | 2 | emulator-verified |
| 0x00f4 | [ServerPathMissionAdvanced](#0x00f4) | S→C | 1 | oracle-verified |
| 0x00f5 | [ServerPathExplorerPowerMapStarted](#0x00f5) | S→C | 2 | emulator-verified |
| 0x00f6 | [ServerPathExplorerPowerMapEntered](#0x00f6) | S→C | 1 | emulator-verified |
| 0x00f7 | [ServerPathExplorerPowerMapExited](#0x00f7) | S→C | 1 | emulator-verified |
| 0x00f8 | [ServerPathExplorerPowerMapFailed](#0x00f8) | S→C | 1 | emulator-verified |
| 0x00f9 | [ClientPathExplorerPowerMapProgress](#0x00f9) | C→S | 1 | emulator-verified |
| 0x00fa | [ServerPathExplorerPowerMapWaiting](#0x00fa) | S→C | 1 | emulator-verified |
| 0x015f | [ClientPathScientistDismissScanbotPathAction](#0x015f) | C→S | 0 | emulator-verified |
| 0x0180 | [ClientPathScientistRequestScanbot](#0x0180) | C→S | 2 | emulator-verified |
| 0x0188 | [ServerFlightPathUpdate](#0x0188) | S→C | 2 | oracle-verified |
| 0x01aa | [ServerPathUpdateXP](#0x01aa) | S→C | 1 | oracle-verified |
| 0x0667 | [ServerPathScientistExperimentationInvoke](#0x0667) | S→C | 2 | emulator-verified |
| 0x0669 | [ServerPathScientistScanbotState](#0x0669) | S→C | 2 | emulator-verified |
| 0x066a | [ClientPathMissionAttemptScientistExperimentation](#0x066a) | C→S | 1 | emulator-verified |
| 0x066c | [ServerPathSettlerBuildResult](#0x066c) | S→C | 3 | emulator-verified |
| 0x066d | [ServerPathSettlerBuildInvoke](#0x066d) | S→C | 3 | emulator-verified |
| 0x066e | [ServerPathSettlerBuildStatusList](#0x066e) | S→C | 3 | emulator-verified |
| 0x066f | [ServerPathSettlerHubReward](#0x066f) | S→C | 1 | emulator-verified |
| 0x0670 | [ClientPathSettlerImprovementBuildTier](#0x0670) | C→S | 2 | emulator-verified |
| 0x0671 | [ServerPathSettlerBuildStatus](#0x0671) | S→C | 2 | emulator-verified |
| 0x0672 | [ServerPathSettlerNotifyUse](#0x0672) | S→C | 2 | emulator-verified |
| 0x0673 | [ServerPathSettlerInfrastructureComplete](#0x0673) | S→C | 1 | emulator-verified |
| 0x0674 | [ServerPathSettlerInfrastructureUpdated](#0x0674) | S→C | 3 | emulator-verified |
| 0x0675 | [ServerPathSettlerInfrastructureStarted](#0x0675) | S→C | 1 | emulator-verified |
| 0x0676 | [ServerPathSoldierSoldierBuildInvoke](#0x0676) | S→C | 4 | emulator-verified |
| 0x0677 | [ServerPathSoldierTriggerOrdersTextOnUnit](#0x0677) | S→C | 2 | emulator-verified |
| 0x0678 | [ServerPathSoldierTowerDefenseUnitUpdate](#0x0678) | S→C | 3 | emulator-verified |
| 0x0679 | [ServerPathSoldierHoldOutNextWave](#0x0679) | S→C | 3 | emulator-verified |
| 0x067a | [ServerPathSoldierTowerDefenseUnitRemove](#0x067a) | S→C | 2 | emulator-verified |
| 0x067b | [ServerPathSoldierHoldoutStatus](#0x067b) | S→C | 11 | emulator-verified |
| 0x067c | [ServerPathSoldierHoldoutEnd](#0x067c) | S→C | 2 | emulator-verified |
| 0x067d | [ClientPathSoldierImprovementBuild](#0x067d) | C→S | 1 | emulator-verified |
| 0x067e | [ServerPathSoliderWhackAMoleBurrows](#0x067e) | S→C | 3 | emulator-verified |
| 0x067f | [ServerPathSoldierHoldoutDeath](#0x067f) | S→C | 1 | emulator-verified |
| 0x0680 | [ServerPathSoldierBuildCredits](#0x0680) | S→C | 2 | emulator-verified |
| 0x0681 | [ServerPathSoldierAddTowerDefense](#0x0681) | S→C | 2 | emulator-verified |
| 0x068c | [ClientPathScientistSetScannerName](#0x068c) | C→S | 3 | emulator-verified |
| 0x06b2 | [ClientPathChangeRequest](#0x06b2) | C→S | 2 | emulator-verified |
| 0x06b3 | [ServerPathChangeResult](#0x06b3) | S→C | 1 | oracle-verified |
| 0x06b4 | [ServerPathRefresh](#0x06b4) | S→C | 0 | oracle-verified |
| 0x06b5 | [ServerPathEpisodeProgress](#0x06b5) | S→C | 3 | oracle-verified |
| 0x06b6 | [ServerPathExplorerScavengerHuntClueRemoveByClueIdAndUnitId](#0x06b6) | S→C | 2 | emulator-verified |
| 0x06b7 | [ServerPathExplorerScavengerHuntClueRemoveByClueId](#0x06b7) | S→C | 1 | emulator-verified |
| 0x06b8 | [ServerPathExplorerScavengerHuntClueAddWorldLocation](#0x06b8) | S→C | 2 | emulator-verified |
| 0x06b9 | [ServerPathExplorerScavengerHuntClueAddUnitList](#0x06b9) | S→C | 3 | emulator-verified |
| 0x06ba | [ServerPathMissionActivate](#0x06ba) | S→C | 2 | oracle-verified |
| 0x06bb | [ServerPathMissionUpdate](#0x06bb) | S→C | 4 | oracle-verified |
| 0x06bc | [ServerPathInitialise](#0x06bc) | S→C | 4 | oracle-verified |
| 0x06bd | [ClientPathUnlockRequest](#0x06bd) | C→S | 1 | emulator-verified |
| 0x06be | [ServerPathUnlockResult](#0x06be) | S→C | 2 | oracle-verified |
| 0x06bf | [ServerPathSetCurrentEpisode](#0x06bf) | S→C | 2 | oracle-verified |
| 0x08b2 | [ServerPathScientistAddCreatureInfoToCreature](#0x08b2) | S→C | 2 | emulator-verified |
| 0x08b3 | [ServerPathScientistUnitScanParameters](#0x08b3) | S→C | 3 | oracle-verified |
| 0x08b4 | [ServerPathScientistAddSpecimenSurveyToCreature](#0x08b4) | S→C | 3 | emulator-verified |
| 0x08b5 | [ServerPathScientistAddFieldStudyToCreature](#0x08b5) | S→C | 2 | emulator-verified |
| 0x08b6 | [ServerPathSettlerAddImprovementInfoToUnit](#0x08b6) | S→C | 7 | emulator-verified |
| 0x08b7 | [ServerPathSettlerHubUpdate](#0x08b7) | S→C | 2 | emulator-verified |
| 0x08b8 | [ServerSetUnitPathType](#0x08b8) | S→C | 2 | oracle-verified |

<a id="0x0099"></a>
### 0x0099 ClientCastPathExplorerSearching

**Direction:** client → server · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | ClientSpellCastUniqueID | uint | 32 |  |
| 1 | SearchRadiusBand | uint | 2 |  |
| 2 | PathExplorerScavengerClueId | uint | 14 |  |

Fixed size: 48 bits (6 bytes after padding).

<a id="0x00f0"></a>
### 0x00f0 ClientPathScientistDismissScanbot

**Direction:** client → server · **Confidence:** emulator-verified

*No payload: the message is just its opcode.*

Fixed size: 0 bits (0 bytes after padding).

<a id="0x00f3"></a>
### 0x00f3 ClientPathExplorerProgressReport

**Direction:** client → server · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathMissionId | uint | 15 |  |
| 1 | ExplorerNodeIndex | uint | 32 |  |

Fixed size: 47 bits (6 bytes after padding).

<a id="0x00f4"></a>
### 0x00f4 ServerPathMissionAdvanced

**Direction:** server → client · **Confidence:** oracle-verified

> The field holds the id of the PathExplorerPowerMap row (the mission's `objectId`), not the PathMission's: the client looks for a mission of type 18 with it (0x1404804a0) and ignores the message when there is none.

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathMissionId | uint | 14 |  |

Fixed size: 14 bits (2 bytes after padding). Bezgelor's encoder is accepted by the client parser (`apps/bezgelor_protocol/test/client_oracle/path_packets_test.exs`).

<a id="0x00f5"></a>
### 0x00f5 ServerPathExplorerPowerMapStarted

**Direction:** server → client · **Confidence:** emulator-verified

> The field holds the id of the PathExplorerPowerMap row (the mission's `objectId`), not the PathMission's: the client looks for a mission of type 18 with it (0x1404804a0) and ignores the message when there is none.

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathMissionId | uint | 14 |  |
| 1 | UnitId | uint | 32 |  |

Fixed size: 46 bits (6 bytes after padding).

<a id="0x00f6"></a>
### 0x00f6 ServerPathExplorerPowerMapEntered

**Direction:** server → client · **Confidence:** emulator-verified

> The field holds the id of the PathExplorerPowerMap row (the mission's `objectId`), not the PathMission's: the client looks for a mission of type 18 with it (0x1404804a0) and ignores the message when there is none.

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathMissionId | uint | 14 |  |

Fixed size: 14 bits (2 bytes after padding).

<a id="0x00f7"></a>
### 0x00f7 ServerPathExplorerPowerMapExited

**Direction:** server → client · **Confidence:** emulator-verified

> The field holds the id of the PathExplorerPowerMap row (the mission's `objectId`), not the PathMission's: the client looks for a mission of type 18 with it (0x1404804a0) and ignores the message when there is none.

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathMissionId | uint | 14 |  |

Fixed size: 14 bits (2 bytes after padding).

<a id="0x00f8"></a>
### 0x00f8 ServerPathExplorerPowerMapFailed

**Direction:** server → client · **Confidence:** emulator-verified

> The field holds the id of the PathExplorerPowerMap row (the mission's `objectId`), not the PathMission's: the client looks for a mission of type 18 with it (0x1404804a0) and ignores the message when there is none.

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathMissionId | uint | 14 |  |

Fixed size: 14 bits (2 bytes after padding).

<a id="0x00f9"></a>
### 0x00f9 ClientPathExplorerPowerMapProgress

**Direction:** client → server · **Confidence:** emulator-verified

> The player presses Start in a power map's window, or the path action key, at its start (0x14056fedf). The field holds the id of the PathExplorerPowerMap row (the mission's `objectId`), not the PathMission's.

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathMissionId | uint | 14 |  |

Fixed size: 14 bits (2 bytes after padding).

<a id="0x00fa"></a>
### 0x00fa ServerPathExplorerPowerMapWaiting

**Direction:** server → client · **Confidence:** emulator-verified

> The field holds the id of the PathExplorerPowerMap row (the mission's `objectId`), not the PathMission's: the client looks for a mission of type 18 with it (0x1404804a0) and ignores the message when there is none.

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathMissionId | uint | 14 |  |

Fixed size: 14 bits (2 bytes after padding).

<a id="0x015f"></a>
### 0x015f ClientPathScientistDismissScanbotPathAction

**Direction:** client → server · **Confidence:** emulator-verified

> Despite its name, this is the Scientist's Scan button and key (`PlayerPathLib.PathAction`) while the scanbot is out: the client's path action function (0x140571200) sends it in place of the summon (0x0180). The server scans the player's target and keeps the bot; dismissing is 0x00f0.

*No payload: the message is just its opcode.*

Fixed size: 0 bits (0 bytes after padding).

<a id="0x0180"></a>
### 0x0180 ClientPathScientistRequestScanbot

**Direction:** client → server · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | ScanbotProfile | uint | 32 |  |
| 1 | IsGameCommand | bool | 1 | client writes (value != 0) |

Fixed size: 33 bits (5 bytes after padding).

<a id="0x0188"></a>
### 0x0188 ServerFlightPathUpdate

**Direction:** server → client · **Confidence:** oracle-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | Field0 | uint | 32 |  |
| 1 | Field1 | bytes | 8·n | length = `Field0` × 4 bytes |

Bezgelor's encoder is accepted by the client parser (`apps/bezgelor_protocol/test/client_oracle/taxi_packets_test.exs`).

<details><summary>Structure (pseudocode)</summary>

```
Field0 = read_bits(32)
Field1 = read_bytes(Field0 * 4)
```

</details>

<a id="0x01aa"></a>
### 0x01aa ServerPathUpdateXP

**Direction:** server → client · **Confidence:** oracle-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | TotalXP | uint | 32 |  |

Fixed size: 32 bits (4 bytes after padding). Bezgelor's encoder is accepted by the client parser (`apps/bezgelor_protocol/test/client_oracle/path_packets_test.exs`).

<a id="0x0667"></a>
### 0x0667 ServerPathScientistExperimentationInvoke

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | UnitId | uint | 32 |  |
| 1 | CurrentPattern | bytes | 128 | length = 16 bytes |

Fixed size: 160 bits (20 bytes after padding).

<details><summary>Structure (pseudocode)</summary>

```
UnitId = read_bits(32)
CurrentPattern = read_bytes(16)
```

</details>

<a id="0x0669"></a>
### 0x0669 ServerPathScientistScanbotState

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | ScanbotUnitId | uint | 32 |  |
| 1 | ScanbotCooldownMS | uint | 32 |  |

Fixed size: 64 bits (8 bytes after padding).

<a id="0x066a"></a>
### 0x066a ClientPathMissionAttemptScientistExperimentation

**Direction:** client → server · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | Choices | bytes | 128 | length = 16 bytes |

Fixed size: 128 bits (16 bytes after padding).

<details><summary>Structure (pseudocode)</summary>

```
Choices = read_bytes(16)
```

</details>

<a id="0x066c"></a>
### 0x066c ServerPathSettlerBuildResult

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | Result | uint | 32 |  |
| 1 | Unknown | uint | 15 |  |
| 2 | PathSettlerImprovementGroupId | uint | 14 |  |

Fixed size: 61 bits (8 bytes after padding).

<a id="0x066d"></a>
### 0x066d ServerPathSettlerBuildInvoke

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | SettlerHubUnitId | uint | 32 |  |
| 1 | PathSettlerImprovementGroupIdsCount | uint | 32 |  |
| 2 | PathSettlerImprovementGroupIds | bytes | 8·n | length = `PathSettlerImprovementGroupIdsCount` × 4 bytes |

<details><summary>Structure (pseudocode)</summary>

```
SettlerHubUnitId = read_bits(32)
PathSettlerImprovementGroupIdsCount = read_bits(32)
PathSettlerImprovementGroupIds = read_bytes(PathSettlerImprovementGroupIdsCount * 4)
```

</details>

<a id="0x066e"></a>
### 0x066e ServerPathSettlerBuildStatusList

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathSettlerHubId | uint | 14 |  |
| 1 | ImprovementGroupStatusesCount | uint | 32 |  |
| 2 | ImprovementGroupStatuses | array | var | count = `ImprovementGroupStatusesCount` |
| 2.0 | &emsp;↳ SettlerImprovementGroupStatus | [SettlerImprovementGroupStatus](../structs.md#s2c-settlerimprovementgroupstatus) | 110 |  |

<details><summary>Structure (pseudocode)</summary>

```
PathSettlerHubId = read_bits(14)
ImprovementGroupStatusesCount = read_bits(32)
repeat ImprovementGroupStatusesCount times:  # ImprovementGroupStatuses[]
    SettlerImprovementGroupStatus = read_SettlerImprovementGroupStatus()
```

</details>

<a id="0x066f"></a>
### 0x066f ServerPathSettlerHubReward

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathSettlerHubId | uint | 14 |  |

Fixed size: 14 bits (2 bytes after padding).

<a id="0x0670"></a>
### 0x0670 ClientPathSettlerImprovementBuildTier

**Direction:** client → server · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathSettlerImprovementGroupId | uint | 14 |  |
| 1 | BuildTier | uint | 32 |  |

Fixed size: 46 bits (6 bytes after padding).

<a id="0x0671"></a>
### 0x0671 ServerPathSettlerBuildStatus

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathSettlerHubId | uint | 14 |  |
| 1 | SettlerImprovementGroupStatus | [SettlerImprovementGroupStatus](../structs.md#s2c-settlerimprovementgroupstatus) | 110 |  |

Fixed size: 124 bits (16 bytes after padding).

<details><summary>Structure (pseudocode)</summary>

```
PathSettlerHubId = read_bits(14)
SettlerImprovementGroupStatus = read_SettlerImprovementGroupStatus()
```

</details>

<a id="0x0672"></a>
### 0x0672 ServerPathSettlerNotifyUse

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathSettlerImprovementGroupId | uint | 14 |  |
| 1 | Name | wstring | 1+7/15+16·n |  |

<a id="0x0673"></a>
### 0x0673 ServerPathSettlerInfrastructureComplete

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | Unused | uint | 32 |  |

Fixed size: 32 bits (4 bytes after padding).

<a id="0x0674"></a>
### 0x0674 ServerPathSettlerInfrastructureUpdated

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathMissionId | uint | 32 |  |
| 1 | State | uint | 2 |  |
| 2 | PercentComplete | float | 32 |  |

Fixed size: 66 bits (9 bytes after padding).

<a id="0x0675"></a>
### 0x0675 ServerPathSettlerInfrastructureStarted

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | Unused | uint | 32 |  |

Fixed size: 32 bits (4 bytes after padding).

<a id="0x0676"></a>
### 0x0676 ServerPathSoldierSoldierBuildInvoke

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | UnitId | uint | 32 |  |
| 1 | PathSoldierEventId | uint | 14 |  |
| 2 | TowerDefenseIdsCount | uint | 32 |  |
| 3 | TowerDefenseIds | bytes | 8·n | length = `TowerDefenseIdsCount` × 4 bytes |

<details><summary>Structure (pseudocode)</summary>

```
UnitId = read_bits(32)
PathSoldierEventId = read_bits(14)
TowerDefenseIdsCount = read_bits(32)
TowerDefenseIds = read_bytes(TowerDefenseIdsCount * 4)
```

</details>

<a id="0x0677"></a>
### 0x0677 ServerPathSoldierTriggerOrdersTextOnUnit

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathMissionId | uint | 15 |  |
| 1 | UnitId | uint | 32 |  |

Fixed size: 47 bits (6 bytes after padding).

<a id="0x0678"></a>
### 0x0678 ServerPathSoldierTowerDefenseUnitUpdate

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathSoldierEventId | uint | 14 |  |
| 1 | Struct_14007a040 | [Struct_14007a040](../structs.md#s2c-struct-14007a040) | 64 |  |
| 2 | MaxHealth | float | 32 |  |

Fixed size: 110 bits (14 bytes after padding).

<details><summary>Structure (pseudocode)</summary>

```
PathSoldierEventId = read_bits(14)
Struct_14007a040 = read_Struct_14007a040()
MaxHealth = read_float32()
```

</details>

<a id="0x0679"></a>
### 0x0679 ServerPathSoldierHoldOutNextWave

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathSoldierEventId | uint | 14 |  |
| 1 | WaveIndex | uint | 32 |  |
| 2 | IsBoss | uint | 1 |  |

Fixed size: 47 bits (6 bytes after padding).

<a id="0x067a"></a>
### 0x067a ServerPathSoldierTowerDefenseUnitRemove

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathSoldierEventId | uint | 14 |  |
| 1 | Struct_14007a040 | [Struct_14007a040](../structs.md#s2c-struct-14007a040) | 64 |  |

Fixed size: 78 bits (10 bytes after padding).

<details><summary>Structure (pseudocode)</summary>

```
PathSoldierEventId = read_bits(14)
Struct_14007a040 = read_Struct_14007a040()
```

</details>

<a id="0x067b"></a>
### 0x067b ServerPathSoldierHoldoutStatus

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathSoldierEventId | uint | 14 |  |
| 1 | UnitsCount | uint | 32 |  |
| 2 | Units | array | var | count = `UnitsCount` |
| 2.0 | &emsp;↳ Struct_14007a040 | [Struct_14007a040](../structs.md#s2c-struct-14007a040) | 64 |  |
| 3 | UnitId | uint | 32 |  |
| 4 | IsBoss | uint | 1 |  |
| 5 | Mode | uint | 32 |  |
| 6 | DelayTime | uint | 32 |  |
| 7 | WaveIndex | uint | 32 |  |
| 8 | MaxDefendHealth | float | 32 |  |
| 9 | MaxAuxiliaryHealth | float | 32 |  |
| 10 | StartTimeOffset | uint | 32 |  |

<details><summary>Structure (pseudocode)</summary>

```
PathSoldierEventId = read_bits(14)
UnitsCount = read_bits(32)
repeat UnitsCount times:  # Units[]
    Struct_14007a040 = read_Struct_14007a040()
UnitId = read_bits(32)
IsBoss = read_bits(1)
Mode = read_bits(32)
DelayTime = read_bits(32)
WaveIndex = read_bits(32)
MaxDefendHealth = read_float32()
MaxAuxiliaryHealth = read_float32()
StartTimeOffset = read_bits(32)
```

</details>

<a id="0x067c"></a>
### 0x067c ServerPathSoldierHoldoutEnd

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathSoldierEventId | uint | 14 |  |
| 1 | Reason | uint | 32 |  |

Fixed size: 46 bits (6 bytes after padding).

<a id="0x067d"></a>
### 0x067d ClientPathSoldierImprovementBuild

**Direction:** client → server · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathSoldierTowerDefenseId | uint | 14 |  |

Fixed size: 14 bits (2 bytes after padding).

<a id="0x067e"></a>
### 0x067e ServerPathSoliderWhackAMoleBurrows

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | DelayUntilPop | uint | 32 |  |
| 1 | UnitIdsCount | uint | 32 |  |
| 2 | UnitIds | bytes | 8·n | length = `UnitIdsCount` × 4 bytes |

<details><summary>Structure (pseudocode)</summary>

```
DelayUntilPop = read_bits(32)
UnitIdsCount = read_bits(32)
UnitIds = read_bytes(UnitIdsCount * 4)
```

</details>

<a id="0x067f"></a>
### 0x067f ServerPathSoldierHoldoutDeath

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathSoldierEventId | uint | 14 |  |

Fixed size: 14 bits (2 bytes after padding).

<a id="0x0680"></a>
### 0x0680 ServerPathSoldierBuildCredits

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathSoldierEventId | uint | 14 |  |
| 1 | BuildCredits | uint | 32 |  |

Fixed size: 46 bits (6 bytes after padding).

<a id="0x0681"></a>
### 0x0681 ServerPathSoldierAddTowerDefense

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathSoldierEventId | uint | 14 |  |
| 1 | PathSoldierTowerDefenseId | uint | 14 |  |

Fixed size: 28 bits (4 bytes after padding).

<a id="0x068c"></a>
### 0x068c ClientPathScientistSetScannerName

**Direction:** client → server · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PetType | uint | 2 |  |
| 1 | PathScientistScanBotProfileId | uint | 32 |  |
| 2 | Name | wstring | 1+7/15+16·n |  |

<a id="0x06b2"></a>
### 0x06b2 ClientPathChangeRequest

**Direction:** client → server · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | Path | uint | 3 |  |
| 1 | OnCooldown | bool | 1 | client writes (value != 0) |

Fixed size: 4 bits (1 bytes after padding).

<a id="0x06b3"></a>
### 0x06b3 ServerPathChangeResult

**Direction:** server → client · **Confidence:** oracle-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | Result | uint | 8 |  |

Fixed size: 8 bits (1 bytes after padding). Bezgelor's encoder is accepted by the client parser (`apps/bezgelor_protocol/test/client_oracle/path_packets_test.exs`).

<a id="0x06b4"></a>
### 0x06b4 ServerPathRefresh

**Direction:** server → client · **Confidence:** oracle-verified

*No payload: the message is just its opcode.*

Fixed size: 0 bits (0 bytes after padding). Bezgelor's encoder is accepted by the client parser (`apps/bezgelor_protocol/test/client_oracle/path_packets_test.exs`).

<a id="0x06b5"></a>
### 0x06b5 ServerPathEpisodeProgress

**Direction:** server → client · **Confidence:** oracle-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | EpisodeId | uint | 14 |  |
| 1 | MissionsCount | uint | 16 |  |
| 2 | Missions | array | var | count = `MissionsCount` |
| 2.0 | &emsp;↳ Struct_14008d580 | [Struct_14008d580](../structs.md#s2c-struct-14008d580) | 80 |  |

Bezgelor's encoder is accepted by the client parser (`apps/bezgelor_protocol/test/client_oracle/path_packets_test.exs`).

<details><summary>Structure (pseudocode)</summary>

```
EpisodeId = read_bits(14)
MissionsCount = read_bits(16)
repeat MissionsCount times:  # Missions[]
    Struct_14008d580 = read_Struct_14008d580()
```

</details>

<a id="0x06b6"></a>
### 0x06b6 ServerPathExplorerScavengerHuntClueRemoveByClueIdAndUnitId

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathExplorerScavengerClueId | uint | 14 |  |
| 1 | UnitId | uint | 32 |  |

Fixed size: 46 bits (6 bytes after padding).

<a id="0x06b7"></a>
### 0x06b7 ServerPathExplorerScavengerHuntClueRemoveByClueId

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathExplorerScavengerClueId | uint | 14 |  |

Fixed size: 14 bits (2 bytes after padding).

<a id="0x06b8"></a>
### 0x06b8 ServerPathExplorerScavengerHuntClueAddWorldLocation

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | WorldLocation2Id | uint | 17 |  |
| 1 | PathExplorerScavengerClueId | uint | 14 |  |

Fixed size: 31 bits (4 bytes after padding).

<a id="0x06b9"></a>
### 0x06b9 ServerPathExplorerScavengerHuntClueAddUnitList

**Direction:** server → client · **Confidence:** emulator-verified

> NexusForever's `ServerPathExplorerScavengerHuntClueAddUnitList` is shaped differently from the client's layout here (see the [layout notes](../layout-notes.md#0x06b9-s2c)); names are only taken where fields line up exactly.

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | Field0 | uint | 14 |  |
| 1 | Field1 | uint | 32 |  |
| 2 | Field2 | bytes | 8·n | length = `Field1` × 4 bytes |

<details><summary>Structure (pseudocode)</summary>

```
Field0 = read_bits(14)
Field1 = read_bits(32)
Field2 = read_bytes(Field1 * 4)
```

</details>

<a id="0x06ba"></a>
### 0x06ba ServerPathMissionActivate

**Direction:** server → client · **Confidence:** oracle-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | MissionsCount | uint | 32 |  |
| 1 | Missions | array | var | count = `MissionsCount` |
| 1.0 | &emsp;↳ Mission | [Mission](../structs.md#s2c-mission) | 115 |  |

Bezgelor's encoder is accepted by the client parser (`apps/bezgelor_protocol/test/client_oracle/path_packets_test.exs`).

<details><summary>Structure (pseudocode)</summary>

```
MissionsCount = read_bits(32)
repeat MissionsCount times:  # Missions[]
    Mission = read_Mission()
```

</details>

<a id="0x06bb"></a>
### 0x06bb ServerPathMissionUpdate

**Direction:** server → client · **Confidence:** oracle-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | PathMissionId | uint | 15 |  |
| 1 | Completed | uint | 1 |  |
| 2 | ObjectiveCompletionFlags | uint | 32 |  |
| 3 | StateFlags | uint | 32 |  |

Fixed size: 80 bits (10 bytes after padding). Bezgelor's encoder is accepted by the client parser (`apps/bezgelor_protocol/test/client_oracle/path_packets_test.exs`).

<a id="0x06bc"></a>
### 0x06bc ServerPathInitialise

**Direction:** server → client · **Confidence:** oracle-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | ActivePath | uint | 3 |  |
| 1 | PathProgress | bytes | 128 | length = 16 bytes |
| 2 | PathUnlockedMask | uint | 4 |  |
| 3 | TimeSinceLastActivateInDays | float | 32 |  |

Fixed size: 167 bits (21 bytes after padding). Bezgelor's encoder is accepted by the client parser (`apps/bezgelor_protocol/test/client_oracle/path_packets_test.exs`).

<details><summary>Structure (pseudocode)</summary>

```
ActivePath = read_bits(3)
PathProgress = read_bytes(16)
PathUnlockedMask = read_bits(4)
TimeSinceLastActivateInDays = read_float32()
```

</details>

<a id="0x06bd"></a>
### 0x06bd ClientPathUnlockRequest

**Direction:** client → server · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | Path | uint | 3 |  |

Fixed size: 3 bits (1 bytes after padding).

<a id="0x06be"></a>
### 0x06be ServerPathUnlockResult

**Direction:** server → client · **Confidence:** oracle-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | Result | uint | 8 |  |
| 1 | UnlockedPathMask | uint | 4 | **NF model: 64 bits** (implicit default) |

Fixed size: 12 bits (2 bytes after padding). Bezgelor's encoder is accepted by the client parser (`apps/bezgelor_protocol/test/client_oracle/path_packets_test.exs`).

<a id="0x06bf"></a>
### 0x06bf ServerPathSetCurrentEpisode

**Direction:** server → client · **Confidence:** oracle-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | Unused | uint | 15 |  |
| 1 | PathEpisodeId | uint | 14 |  |

Fixed size: 29 bits (4 bytes after padding). Bezgelor's encoder is accepted by the client parser (`apps/bezgelor_protocol/test/client_oracle/path_packets_test.exs`).

<a id="0x08b2"></a>
### 0x08b2 ServerPathScientistAddCreatureInfoToCreature

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | UnitId | uint | 32 |  |
| 1 | PathScientistCreatureInfoId | uint | 14 |  |

Fixed size: 46 bits (6 bytes after padding).

<a id="0x08b3"></a>
### 0x08b3 ServerPathScientistUnitScanParameters

**Direction:** server → client · **Confidence:** oracle-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | UnitId | uint | 32 |  |
| 1 | ScanRewardFlags | uint | 32 |  |
| 2 | IsScannable | uint | 1 |  |

Fixed size: 65 bits (9 bytes after padding). Bezgelor's encoder is accepted by the client parser (`apps/bezgelor_protocol/test/client_oracle/mount_packets_test.exs`).

<a id="0x08b4"></a>
### 0x08b4 ServerPathScientistAddSpecimenSurveyToCreature

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | UnitId | uint | 32 |  |
| 1 | PathScientistSpecimenSurveyId | uint | 14 |  |
| 2 | ObjectiveIndex | uint | 32 |  |

Fixed size: 78 bits (10 bytes after padding).

<a id="0x08b5"></a>
### 0x08b5 ServerPathScientistAddFieldStudyToCreature

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | UnitId | uint | 32 |  |
| 1 | PathScientistFieldStudyId | uint | 14 |  |

Fixed size: 46 bits (6 bytes after padding).

<a id="0x08b6"></a>
### 0x08b6 ServerPathSettlerAddImprovementInfoToUnit

**Direction:** server → client · **Confidence:** emulator-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | UnitId | uint | 32 |  |
| 1 | PathSettlerImprovementGroupId | uint | 14 |  |
| 2 | RemainingTime | uint | 32 |  |
| 3 | OwnersCount | uint | 32 |  |
| 4 | Owners | array | var | count = `OwnersCount` |
| 4.0 | &emsp;↳ Owner | wstring | 1+7/15+16·n |  |
| 5 | ImprovementsCount | uint | 32 |  |
| 6 | Improvements | array | var | count = `ImprovementsCount` |
| 6.0 | &emsp;↳ Name | wstring | 1+7/15+16·n |  |
| 6.1 | &emsp;↳ Tier | uint | 32 |  |

<details><summary>Structure (pseudocode)</summary>

```
UnitId = read_bits(32)
PathSettlerImprovementGroupId = read_bits(14)
RemainingTime = read_bits(32)
OwnersCount = read_bits(32)
repeat OwnersCount times:  # Owners[]
    Owner = read_wstring()
ImprovementsCount = read_bits(32)
repeat ImprovementsCount times:  # Improvements[]
    Name = read_wstring()
    Tier = read_bits(32)
```

</details>

<a id="0x08b7"></a>
### 0x08b7 ServerPathSettlerHubUpdate

**Direction:** server → client · **Confidence:** emulator-verified

> NexusForever's `ServerPathSettlerHubUpdate` is shaped differently from the client's layout here (see the [layout notes](../layout-notes.md#0x08b7-s2c)); names are only taken where fields line up exactly.

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | Field0 | uint | 14 |  |
| 1 | Field1 | bytes | 96 | length = 12 bytes |

Fixed size: 110 bits (14 bytes after padding).

<details><summary>Structure (pseudocode)</summary>

```
Field0 = read_bits(14)
Field1 = read_bytes(12)
```

</details>

<a id="0x08b8"></a>
### 0x08b8 ServerSetUnitPathType

**Direction:** server → client · **Confidence:** oracle-verified

| # | Name | Type | Bits | Notes |
|---|---|---|---|---|
| 0 | UnitId | uint | 32 |  |
| 1 | Path | uint | 3 |  |

Fixed size: 35 bits (5 bytes after padding). Bezgelor's encoder is accepted by the client parser (`apps/bezgelor_protocol/test/client_oracle/path_packets_test.exs`).

