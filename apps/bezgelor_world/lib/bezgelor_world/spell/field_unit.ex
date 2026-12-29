defmodule BezgelorWorld.Spell.FieldUnit do
  @moduledoc """
  The invisible unit a ground-targeted cast is aimed at: retail's "field spell" unit.

  ## Evidence

    * **The data.** Spell4Base `creature2IdPositionalAoe` names a Creature2 for 3,045 of the 44,838
      bases, nearly all of a ground-targeting mechanic (Spell4TargetMechanics targetType 4:
      mechanic 10 has 922 bases with one and 35 without, 18 has 758/32, 19 830/34). The units named
      most are 16623 "Hostile Invisible Unit for Fields (0 hit radius)" (1,945 bases), 4064 "Hostile
      Invisible Unit for Fields (1.2 hit radius)" (390: Fear Fetish Mojo 34610) and 12045 "Friendly
      Invisible Unit for Fields" (63: Voidspring 39134); Tether Mine (38860) and GOOP Cannon
      (36528) name 16623. Their Creature2 description is "Invisible Unit for Field Spell Visuals",
      `CreationTypeEnum` 10 (a Simple entity), level 1, and their model (Creature2ModelInfo 546 and
      2956, display info 21720 and 23539) is `Art\\NPC\\InvisibleMan\\InvisibleMan.m3`: the
      client draws nothing for it but the spell visuals placed on it.
    * **The client takes it from the server.** No client code reading the column was found (its
      name is only the table's column name in the binary); the unit is what the server creates
      (ServerEntityCreate) and names as the cast's primary target.
    * **What the client does with the primary target** (WildStar64.exe 1.7.8.16042):
      ServerSpellStart's PrimaryTargetId (the unpacked struct's +0x18) goes through 0x1405a51a0 and
      0x140561780 to 0x14053d1f0, which keeps it at spell +0x158 (the caster at +0x154) and looks
      the unit up (0x1403d90d0); for the caster's own spell object, ServerSpellConfirmCast's
      PrimaryTargetId (struct +0x8) replaces it there (0x1405a4e60). At ServerSpellGo the spell's missiles (0x140546060 ->
      0x1405458e0) start at the caster for Spell4ClientMissile `originUnitEnum` 0, and 0x140545760
      sends a missile with `targetFlags` 0x2 to the unit at +0x158 when the client knows it (0x4:
      to each unit of the target list but the caster, the primary target and the origin). Fear
      Fetish's water ball 6558 (origin 0, targetFlags 2) therefore flies from the thrower to the
      primary target: with the caster as primary target (what was sent), nowhere. 0x140543460
      times a missile's hit to the primary target when the unit hit is the caster
      (`BezgelorWorld.Spell.Missile`). For a targetType-4 spell, the target-placed telegraphs
      (targetTypeFlags 0x2) take their rotation from the primary target and keep the field
      position (0x140541130 -> 0x140543630, mode 1; docs/research/2026-10-21-ground-targeted-casts.md).

  ## What the server does

  A player's cast of a ground-targeted spell (`ground_position` taken from the client, see
  `BezgelorWorld.Spell.Caster`) whose base names a positional unit spawns that Creature2 at the
  point, facing as the caster (`{:spawn_field_unit, field}`, before ServerSpellStart), and makes it
  the cast's primary target: ServerSpellStart's and ServerSpellConfirmCast's PrimaryTargetId, the
  target the effect rows aimed at the primary target land on (Fear Fetish's SummonCreature, Tether
  Mine's SummonTrap, GOOP Cannon's and Eldan EMP's Proxy rows), the first entry of ServerSpellGo's
  target list. The casts it proxies at the unit carry the unit and the point on.

  **Designed** (docs/design/designed-values.md, "Spells: auras and effects"):

    * the unit goes with its cast: when the cast's ServerSpellFinish goes out, or later, by at least the
      wait of a cast proxied at the unit (such as its missile's flight) and the time its circle is
      drawn (GOOP Cannon's shot: the flight and 1 s); at
      once when the cast ends without running (interrupted, cancelled); at the latest `max_lifetime_ms/0` after it
      appeared (a caster who left the zone);
    * it is never one of the units a telegraph or an AoE takes (it is the point itself), never a
      unit the spell is said to have hit (quest SpellSuccess credit), and it can't be attacked
      (a Simple entity, `Spell.Unit.attackable?/1`).

  Retail's own lifetime for it is not in the data.

  Not every positional unit is invisible: 255 bases name an ordinary creature (`CreationTypeEnum` 0), some
  with a model that is what the player sees of the spell (Tower Defender's Frost, Flame and Lightning Towers
  46712, 46778 and 46779). Such a unit is created as the type its Creature2 names, held at the point (the
  client would otherwise lower it onto the terrain, under a ramp or a floor it was aimed at), and it takes no
  part in a fight (`Spell.Unit.attackable?/1`, `Zone.CreatureCombat.combatant?/1`).
  """

  alias BezgelorCore.{AI, Entity}
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.Traps

  # Creature2 CreationTypeEnum 10 (the invisible field units, 2,786 of the bases that name one): a Simple entity.
  @entity_type_simple 10
  @max_lifetime_ms 60_000

  @type t :: %{
          guid: non_neg_integer(),
          creature_id: pos_integer(),
          position: {float(), float(), float()},
          yaw: float(),
          owner: non_neg_integer()
        }

  @doc "The longest a field unit stays (designed: see the moduledoc)."
  @spec max_lifetime_ms() :: pos_integer()
  def max_lifetime_ms, do: @max_lifetime_ms

  @doc """
  The field unit of a cast of `spell4` placed at `point` by `caster` (a Spell.Unit), with a new
  guid; `nil` when the spell's base names no positional unit.
  """
  @spec new(map(), {number(), number(), number()}, map()) :: t() | nil
  def new(spell4, {x, y, z}, caster) do
    case Store.spell4_positional_unit(spell4) do
      nil ->
        nil

      creature_id ->
        %{
          guid: BezgelorWorld.WorldManager.generate_guid(:creature),
          creature_id: creature_id,
          position: {x / 1, y / 1, z / 1},
          yaw: yaw(caster),
          owner: caster.guid
        }
    end
  end

  @doc """
  The spawn definition of `field` for `BezgelorWorld.Zone.Creatures.spawn_dynamic/2`: its own guid,
  of its Creature2's entity type and faction, still, never coming back.
  """
  @spec spawn_def(t()) :: map()
  def spawn_def(%{position: {x, y, z}} = field) do
    type = Traps.entity_type(field.creature_id)

    %{
      guid: field.guid,
      creature_id: field.creature_id,
      position: [x, y, z],
      rotation: {field.yaw, 0.0, 0.0},
      entity_type: type,
      keep_height: type != @entity_type_simple,
      respawn_time_ms: 0,
      field_unit: field.owner
    }
  end

  @doc """
  `field` as the spell pipeline sees it (a `BezgelorWorld.Spell.Unit` snapshot), for a cast that
  needs it without asking the zone: it stands where it was placed and never changes.
  """
  @spec unit(t()) :: map()
  def unit(field) do
    entity = %Entity{
      guid: field.guid,
      type: :creature,
      creature_id: field.creature_id,
      position: field.position,
      rotation: {field.yaw, 0.0, 0.0},
      level: 1,
      health: 1,
      max_health: 1,
      faction: BezgelorWorld.CreatureProperties.faction(field.creature_id)
    }

    Unit.from_creature(%{
      entity: entity,
      spawn_def: spawn_def(field),
      ai: AI.new(field.position, wander_enabled: false)
    })
  end

  @doc "Is this unit (a Spell.Unit snapshot) a field unit?"
  @spec field_unit?(map()) :: boolean()
  def field_unit?(unit), do: Map.get(unit, :field_unit?, false) == true

  defp yaw(%{rotation: {yaw, _, _}}) when is_number(yaw), do: yaw / 1
  defp yaw(_), do: 0.0
end
