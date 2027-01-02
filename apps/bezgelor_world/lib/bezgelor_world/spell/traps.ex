defmodule BezgelorWorld.Spell.Traps do
  @moduledoc """
  SummonTrap (Spell4Effects type 0x6A): a unit that waits where the spell put it and casts a spell
  when a unit that spell is for (a foe, or an ally) comes near. NexusForever has the type and no
  handler.

  ## Evidence

  The 64 rows all aim at the primary target (targetFlags 2) and read, by the values they share:

    * `dataBits00`: the trap's Creature2 (Tether Mine's 26850 "Stealth Proximity Mine", display
      `PRP_TetherOff_000_BLU.m3`; the Medic's and Engineer's stations, the Esper's Mirage);
    * `dataBits01`: the spell it casts (Tether Mine's 38861 "Stalker - Tether Mine - CC": CCStateSet
      Tether, 7.5 s, on one unit within 5 m by its AoE constraints, `Spell.AoeTargets`);
    * `dataBits02`: 0, 500, 1000 or 2000 (a delay before it is armed, ms);
    * `dataBits04`: a float, 1 to 5.2 m (Tether Mine 5.2: the reach it notices a unit at);
    * `dataBits05`: a Prerequisite the unit that sets it off must meet (58 of the 64 rows). Tether
      Mine's 29445 is OtherPrerequisite (11) on 29442, 29443 and 29444, each "not InTargetGroup"
      (44, NotEqual) of TargetGroups 9019-9024, 10493 and 8414: the Esper's phantoms, geists,
      figments and companions, the Stalker's clones. A class pet doesn't set the mine off. The
      healing traps' (the Medic's 40653, the Esper's Mirage 40682) name allies' conditions;
    * `durationTime`: how long it stays (Tether Mine 30 s; 15 s to 120 s, one 9,999,999).

  Read and not used: `dataBits03` (1 in 19 rows: the Engineer's Personal Defense Unit, the
  Medic's Rejuvenator), `dataBits06` (1 in 47 rows: the healing and pickup traps, the quest
  traps; not Tether Mine's), `dataBits07` (1 in 10: the Rejuvenator, a Pell trap), `dataBits08`
  (1 in 1). They look like flags; none is set on Tether Mine, and no client code was found that
  reads them (the client has no SummonTrap handler). Tether's own AoE constraints (108) have
  `targetSelection` 1, the value of 457 of the 690 rows, read as the nearest (`Spell.AoeTargets`);
  its base names no AoE TargetGroup (`targetGroupIdAoeGroup` 0).

  The tooltip of Tether Mine 38860 (Spell4 localizedTextIdActionBarTooltip 311984): "Deploy a mine,
  lasting 30s, at the targeted area. The first foe that walks into the mine will be Tethered."
  Its row lands on the cast's field unit (`Spell.FieldUnit`), the point the player placed.

  ## What the server does

  `actions/4` turns each row into `{:summon_trap, caster_guid, trap}`; `BezgelorWorld.Zone.Traps`
  places the unit, arms it, and when the first unit it waits for comes within the reach, the
  owner casts the trap's spell at that unit, placed at the trap (so the spell's AoE
  constraints are counted from it) and from it (a Tether is anchored on it, `Spell.Tether`); the
  spent trap stays while its spell's effects last. Only a unit meeting `dataBits05` sets it off.

  Whom it waits for (`for`) is whom its spell is for, by the spell's Spell4TargetMechanics flags
  (0x10 foes, 0x8 allies): a unit the owner may hurt, or, for allies, one the owner may heal, the
  owner included. The prerequisite then says which of them:

    * Mirage's 40682: injured (Health below 100%), and in the owner's party (type 106) or holding an
      aura of spell group 700 that the owner put on it, which Mirage's own fluff row does on the caster;
    * Rejuvenator's 40653: the same with group 697, injured or not;
    * the Rupture orb's 37192: injured and under 79337, which only the Esper gets;
    * the Medic's Health Probe's 13867 (60886): injured, in the owner's party or not.

  **Designed** (docs/design/designed-values.md, "Spells: auras and effects"): the owner casts the
  spell (its rows aimed at the caster land on the player: Tether Mine's AMP proc, prerequisite
  37037), the trap is used up by the first unit that sets it off, and `dataBits03` and `dataBits06`
  to `dataBits08` are not read.

  ## A trap placed ahead of its caster

  Rejuvenator's activator goes "in front of the caster" (#2280). Its spell is of target type 7: the client sends
  no point for it (ClientMoveToCast is type 4's alone), and its rows say where that is. One TelegraphDamage row lies
  on the caster (targetTypeFlags 0x1), 15 m ahead (2825, `zPositionOffset`), the other for 60 s at the cast's field
  position (0x8, 2826); its base's `parameterAEDistance` and the first rank's range are 15 m too. `point_ahead/4` is that
  point, where the cast then places its field unit (`Spell.FieldUnit`), the primary target the SummonTrap row lands
  on. Of the SummonTrap spells only Rejuvenator's nine ranks have both rows.

  ## Pickups

  A trap whose spell does nothing but raise a vital (`pickup?/1`: every row a VitalModifier with a
  positive amount) is no trap for a foe but something its owner collects. Two spells do: Make It
  Rain's 41232 (+20 Suit Power; the "Suit Power Spark" of 41247 and 41250 to 41253, "which can be
  picked up to restore 20 Suit Power", text 359341) and the deprecated Medic globes' 43602 (+1
  Actuator). Only the owner sets it off, meeting `dataBits05` as any unit does (the spark's 15239:
  under the AMP, 41220). **Designed**: no source says whether another Stalker with the AMP could
  take a spark; here none can.
  """

  alias BezgelorCore.Telegraph
  alias BezgelorData.{Floors, Store, Terrain}
  alias BezgelorWorld.Spell.{AoeTargets, Vital}

  @effect_summon_trap 0x6A
  @effect_vital_modifier 0x01

  # Spell4TargetMechanics targetType 7, and TelegraphDamage targetTypeFlags on the caster and at the field position.
  @target_type_ahead 7
  @row_on_caster 0x1
  @row_at_field 0x8

  # Target type 8, a spell another one casts at a point; a row on the cast's target, and the telegraphDamageFlags that fix
  # a row where the server says (0x1000 the InitialPositions, 0x4000 the TelegraphPositions).
  @target_type_field 8
  @row_on_target 0x2
  @row_stays 0x5000

  # Designed: terrain this far (m) over the caster's feet, or a floor this far (`Zone.CorpseFall`), is still under them.
  # From there the way to the point ahead goes up or down by at most @way_step for each metre (56 degrees), and at its
  # end to a surface at most @ground_snap away (further is a cliff).
  @on_terrain 0.75
  @floor_step 0.6
  @way_step 1.5
  @ground_snap 10.0
  # UnitProperty2
  @jump_height 129

  @type trap :: %{
          creature_id: non_neg_integer(),
          spell4_id: non_neg_integer(),
          source_spell4_id: non_neg_integer(),
          position: {float(), float(), float()},
          yaw: float(),
          arm_ms: non_neg_integer(),
          radius: float(),
          prerequisite: non_neg_integer(),
          for: :foes | :allies,
          duration_ms: non_neg_integer(),
          pickup: boolean(),
          cast_id: pos_integer() | nil,
          lays_field: boolean()
        }

  @doc "The SummonTrap effect type."
  @spec type() :: non_neg_integer()
  def type, do: @effect_summon_trap

  @doc """
  The `{:summon_trap, caster_guid, trap}` actions of a SummonTrap `effect` on the targets whose
  flags match its targetFlags: one trap at each such target's position. `cast_id` is the cast that places it. Pure.
  """
  @spec actions(map(), [map()], map(), map(), pos_integer() | nil) :: [
          {:summon_trap, non_neg_integer(), trap()}
        ]
  def actions(effect, targets, caster, spell4, cast_id \\ nil) do
    flags = Map.get(effect, :targetFlags, 0) || 0

    for t <- targets,
        Bitwise.band(t.flags, flags) != 0,
        (Map.get(effect, :dataBits00) || 0) > 0,
        do:
          {:summon_trap, caster.guid,
           effect |> trap(t.unit, caster, spell4) |> Map.put(:cast_id, cast_id)}
  end

  @doc "The trap a SummonTrap `effect` of `spell4` places at `at` (a Spell.Unit) for `caster`."
  @spec trap(map(), map(), map(), map()) :: trap()
  def trap(effect, at, caster, spell4) do
    %{
      creature_id: Map.get(effect, :dataBits00) || 0,
      spell4_id: Map.get(effect, :dataBits01) || 0,
      source_spell4_id: Map.get(spell4, :id, 0),
      position: at.position,
      yaw: yaw(caster),
      arm_ms: Map.get(effect, :dataBits02) || 0,
      radius: float(Map.get(effect, :dataBits04) || 0),
      # The Prerequisite the unit that sets it off meets.
      prerequisite: Map.get(effect, :dataBits05) || 0,
      for: set_off_by(Map.get(effect, :dataBits01) || 0),
      duration_ms: Map.get(effect, :durationTime) || 0,
      pickup: pickup?(Map.get(effect, :dataBits01) || 0),
      # The cast that placed it (`actions/5`), and whether its spell is a field on the ground.
      cast_id: nil,
      lays_field: lays_field?(Map.get(effect, :dataBits01) || 0)
    }
  end

  @doc """
  Does `spell4_id`, cast by a trap, lie on the ground where the trap is? A spell for a point (target type 8) whose base
  names a positional unit, with a telegraph on its primary target that has no flag to fix it: the client draws that row on
  the primary target and moves it with that unit (WildStar64.exe 0x140547f77 -> 0x140549b90, spell +0x158). So the target
  must be the invisible unit at the point (`Spell.FieldUnit`), not who set the trap off. Rejuvenator's field (every tier)
  and the Snare (35%, 1 s per pulse, up to 4 s) of a tier 4 Tether Mine (70814).
  """
  @spec lays_field?(non_neg_integer()) :: boolean()
  def lays_field?(spell4_id) do
    with {:ok, spell4} <- Store.get(:spells, spell4_id),
         @target_type_field <- Store.spell4_target_type(spell4),
         unit when is_integer(unit) <- Store.spell4_positional_unit(spell4) do
      Enum.any?(Store.get_spell4_telegraphs(spell4_id), &drawn_on_target?/1)
    else
      _ -> false
    end
  end

  defp drawn_on_target?(row) do
    Bitwise.band(Map.get(row, :targetTypeFlags) || 0, @row_on_target) != 0 and
      Bitwise.band(Map.get(row, :telegraphDamageFlags) || 0, @row_stays) == 0
  end

  @doc "Does `spell4` place its trap at a point ahead of its caster that its own rows give (see the moduledoc)?"
  @spec placed_ahead?(map()) :: boolean()
  def placed_ahead?(spell4), do: row_ahead(spell4) != nil

  @doc """
  The point ahead of `caster` (a Spell.Unit) where `spell4` places its trap, or nil when it places none that way
  (`placed_ahead?/1`). Its height is that of what the caster stands on in world `world_id`, or comes down on from a
  jump, followed to the point: along the terrain and the floors (`BezgelorData.Floors`), up and down their ramps, and
  down to the surface below past an edge. A swimmer's lies at the swimmer's height, or on the shore ahead where that is
  higher. `footing` is the zone's word on the caster (`Zone.FallDamage.footing/2`).
  """
  @spec point_ahead(map(), map(), non_neg_integer() | nil, :ground | :air | :carried | :swimming) ::
          {float(), float(), float()} | nil
  def point_ahead(spell4, caster, world_id, footing \\ :ground)

  def point_ahead(spell4, %{position: {_, _, _} = from} = caster, world_id, footing) do
    with %{} = row <- row_ahead(spell4) do
      {x, y, z} = Telegraph.new(row, from, yaw(caster)).position
      {x, height_ahead(surface_under(world_id, from, footing), world_id, from, {x, y, z}), z}
    end
  end

  def point_ahead(_spell4, _caster, _world_id, _footing), do: nil

  defp row_ahead(%{id: id} = spell4) do
    with @target_type_ahead <- Store.spell4_target_type(spell4),
         true <-
           Enum.any?(
             Store.get_spell4_effects(id),
             &(Map.get(&1, :effectType) == @effect_summon_trap)
           ),
         rows = Store.get_spell4_telegraphs(id),
         true <- Enum.any?(rows, &(Map.get(&1, :targetTypeFlags) == @row_at_field)) do
      Enum.find(
        rows,
        &(Map.get(&1, :targetTypeFlags) == @row_on_caster and
            (Map.get(&1, :zPositionOffset) || 0) > 0)
      )
    else
      _ -> nil
    end
  end

  defp row_ahead(_spell4), do: nil

  defp height_ahead({:own, y}, _world_id, _from, _to), do: y / 1

  # (In the water at the swimmer's height, unless the shore rises above that.)
  defp height_ahead({:water, y}, world_id, _from, {x, _y, z}) do
    case Terrain.height_at(world_id, x, z) do
      ahead when is_number(ahead) and ahead > y and ahead - y <= @ground_snap -> ahead / 1
      _ -> y / 1
    end
  end

  # Along the ground, metre by metre: a ramp or a slope leads up or down, and neither a roof nor the ground under a
  # floor is mistaken for the way. Where no surface goes on (a gap, a wall), the height stays as it was.
  defp height_ahead({kind, under}, world_id, {fx, _, fz}, {tx, _, tz}) do
    metres = max(ceil(:math.sqrt((tx - fx) ** 2 + (tz - fz) ** 2)), 1)

    height =
      Enum.reduce(1..metres, under, fn i, height ->
        point = {fx + (tx - fx) * i / metres, fz + (tz - fz) * i / metres}
        {_known?, surfaces} = surfaces(world_id, point)
        way_on(surfaces, height) || height
      end)

    come_down(kind, surfaces(world_id, {tx, tz}), height) / 1
  end

  # The highest surface a step up or down from `height`: the ramp, not the ground its foot stands on.
  defp way_on(surfaces, height) do
    heights = for {at, _kind} <- surfaces, abs(at - height) <= @way_step, do: at
    Enum.max(heights, fn -> nil end)
  end

  # At the point itself: past an edge the surface below, and for a caster on the terrain the top of a bank. A caster on
  # a floor keeps its height where the floors ahead are not known.
  defp come_down(kind, {known?, surfaces}, height) do
    below =
      for {at, _kind} <- surfaces, at <= height + @way_step, height - at <= @ground_snap, do: at

    bank = for {at, :terrain} <- surfaces, at > height, at - height <= @ground_snap, do: at

    cond do
      kind == :floor and not known? -> height
      below != [] -> Enum.max(below)
      kind == :terrain and bank != [] -> Enum.min(bank)
      true -> height
    end
  end

  # Are the floors at `{x, z}` known, and all its surfaces. (The terrain's own file is finer than the floors' and goes
  # first.)
  defp surfaces(world_id, {x, z}) do
    floors = Floors.at(world_id, x, z)
    known = if floors == :unknown, do: [], else: floors

    case Terrain.height_at(world_id, x, z) do
      nil -> {floors != :unknown, known}
      height -> {floors != :unknown, [{height, :terrain} | for({_, :floor} = f <- known, do: f)]}
    end
  end

  # What the caster at `{x, y, z}` stands on, or is over in a jump, and its height; its `:own` height when nothing
  # better is known, or it is on a unit that carries it (a lift is in neither file). A swimmer is in the water, however
  # far down its bed is; one under the terrain (a cave's water) has no shore on it.
  defp surface_under(world_id, {_x, y, _z}, footing) when world_id == nil or footing == :carried,
    do: {:own, y}

  defp surface_under(world_id, {x, y, z}, :swimming) do
    case Terrain.height_at(world_id, x, z) do
      bed when is_number(bed) and bed <= y + @on_terrain -> {:water, y}
      _ -> {:own, y}
    end
  end

  defp surface_under(world_id, {x, y, z}, footing) do
    {known?, surfaces} = surfaces(world_id, {x, z})
    terrain = highest(surfaces, :terrain, y + @on_terrain)
    floor = highest(surfaces, :floor, y + @floor_step)

    cond do
      # (A floor as good as on the terrain, a road's, is the terrain.)
      floor && (terrain == nil or floor > terrain + @on_terrain) ->
        {:floor, if(y - floor <= @floor_step, do: y, else: floor)}

      terrain && (known? or footing == :air or y - terrain <= jump_height()) ->
        {:terrain, terrain}

      true ->
        {:own, y}
    end
  end

  defp highest(surfaces, kind, limit) do
    heights = for {height, ^kind} <- surfaces, height <= limit, do: height
    Enum.max(heights, fn -> nil end)
  end

  # A player's own jump (UnitProperty2 JumpHeight, 2.5 m): one who is no further above the terrain may be in one.
  defp jump_height, do: Store.unit_property_default(@jump_height)

  @doc "Does the spell a trap casts only raise vitals, so that the trap is its owner's to pick up?"
  @spec pickup?(non_neg_integer()) :: boolean()
  def pickup?(spell4_id) do
    effects = Store.get_spell4_effects(spell4_id)

    effects != [] and
      Enum.all?(effects, fn e ->
        Map.get(e, :effectType) == @effect_vital_modifier and
          Vital.signed(Map.get(e, :dataBits01)) > 0
      end)
  end

  # Whom the trap's spell is for: its base's Spell4TargetMechanics flags, 0x8 allies without 0x10 foes. Any
  # other (Tether Mine's and the quest traps' 0x10, a spell on its own caster) waits for a foe, as before.
  defp set_off_by(spell4_id) do
    with {:ok, spell4} <- Store.get(:spells, spell4_id),
         :allies <- AoeTargets.mechanic_disposition(spell4) do
      :allies
    else
      _ -> :foes
    end
  end

  # dataBits are u32 holding a float's bits.
  defp float(bits) do
    <<f::little-float-32>> = <<bits::little-unsigned-32>>
    f
  end

  defp yaw(%{rotation: {yaw, _, _}}) when is_number(yaw), do: yaw / 1
  defp yaw(_), do: 0.0
end
