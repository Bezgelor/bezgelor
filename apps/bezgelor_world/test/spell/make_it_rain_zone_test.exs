defmodule BezgelorWorld.Spell.MakeItRainZoneTest do
  @moduledoc """
  The Stalker AMP Make It Rain (EldanAugmentation 864, Spell4 41220) in a real zone instance. Its
  tooltip (text 359341): "Landing a hit has a 10% chance to spawn a Suit Power Spark which can be
  picked up to restore 20 Suit Power. Sparks last for 15s." The spark is a SummonTrap row (41247 and
  41250 to 41253: Creature2 39085, 2 m, Prerequisite 15239 "under 41220"), and the spell it casts,
  41232, is one VitalModifier: +20 Suit Power (`Spell.Traps`, `Zone.Traps`).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.AmpWire
  alias BezgelorWorld.Spell.{Traps, Vital}
  alias BezgelorWorld.Zone.Instance
  alias BezgelorWorld.Zone.Traps, as: ZoneTraps

  @moduletag timeout: 120_000

  @owner_id 77_501
  @other_id 77_502
  @pos {1000.0, 10.0, 1000.0}
  # 4 m in front of the owner.
  @foe_pos BezgelorWorld.CombatCase.ahead(@pos, 0.0, 4.0)
  # Out of every reach.
  @away {1000.0, 10.0, 1030.0}

  @amp_spell 41_220
  @spark 41_252
  @sparks [41_247, 41_250, 41_251, 41_252, 41_253]
  @restore 41_232
  @impale 23_161
  @suit_power 8

  setup do
    {zone, world_id} = start_zone()
    owner = enter_player(zone, @owner_id, class: 5, level: 50, position: @pos, health: 1_000_000)
    amp_on(zone, owner)
    {:ok, zone: zone, world_id: world_id, owner: owner}
  end

  test "the data: a spark's spell only restores Suit Power, so it is a pickup; the other traps are not" do
    for spell <- @sparks do
      assert %{pickup: true, creature_id: 39_085, spell4_id: @restore, duration_ms: 15_000} =
               trap(spell)
    end

    # Tether Mine, Mirage, Rejuvenator, Personal Defense Unit, Health Probes.
    for spell <- [38_860, 33_366, 40_653, 44_494, 60_886], do: refute(trap(spell).pickup)
  end

  test "a hit drops a spark at the foe; the Stalker walks onto it and gets 20 Suit Power, once",
       ctx do
    %{zone: zone, owner: owner} = ctx
    foe = spawn_foe(ctx)
    always_proc(zone, owner)
    cast(zone, owner, @impale, foe)

    {_guid, spark} = eventually(fn -> List.first(sparks(zone)) end, 5_000, "no spark was dropped")
    assert spark.owner == owner
    assert spark.source_spell4_id in @sparks
    # Dropped 4 m away: out of the owner's reach, and the foe standing on it does not use it up.
    set_power(zone, owner, 10.0)
    Process.sleep(700)
    assert length(sparks(zone)) == 1
    assert power(zone, owner) == 10.0
    flush_sent()

    move(zone, owner, spark.position)
    eventually(fn -> sparks(zone) == [] end, 3_000, "the owner did not pick the spark up")
    eventually(fn -> power(zone, owner) == 30.0 end, 2_000, "no Suit Power was restored")

    # Staying on the spot gives nothing more.
    assert restores(collect(1_200, @owner_id)) == 1
    assert power(zone, owner) == 30.0
  end

  test "two sparks give one reward each", %{zone: zone, owner: owner} = ctx do
    foe = spawn_foe(ctx)
    drop(zone, owner, foe, 1)
    drop(zone, owner, foe, 2)
    set_power(zone, owner, 10.0)
    flush_sent()

    move(zone, owner, @foe_pos)
    eventually(fn -> sparks(zone) == [] end, 3_000, "the owner did not pick the sparks up")
    assert restores(collect(1_200, @owner_id)) == 2
    assert power(zone, owner) == 50.0
  end

  test "neither another Stalker with the AMP nor a foe under it picks the spark up", ctx do
    %{zone: zone, owner: owner} = ctx
    foe = spawn_foe(ctx)

    other =
      enter_player(zone, @other_id, class: 5, level: 50, position: @away, health: 1_000_000)

    amp_on(zone, other)
    drop(zone, owner, foe, 1)
    set_power(zone, owner, 10.0)
    set_power(zone, other, 10.0)
    flush_sent()

    # Both meet the spark's prerequisite: only who dropped it tells them from the owner.
    auras = zone_state(zone).player_info[other].auras
    :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auras, auras))
    move(zone, other, @foe_pos)
    assert restores(collect(1_200)) == 0
    assert length(sparks(zone)) == 1
    assert power(zone, other) == 10.0
    assert power(zone, owner) == 10.0

    # It was there to be had all along.
    move(zone, owner, @foe_pos)
    eventually(fn -> power(zone, owner) == 30.0 end, 3_000, "the owner did not get its spark")
    assert power(zone, other) == 10.0
  end

  test "a dead owner leaves the spark, and so does one without the AMP", ctx do
    %{zone: zone, owner: owner} = ctx
    foe = spawn_foe(ctx)
    drop(zone, owner, foe, 1)
    state = zone_state(zone)
    [{_guid, spark}] = sparks(zone)
    at_spark = put_in(state.entities[owner].position, spark.position)

    collector =
      &Instance.trap_collector(&1, owner, spark.position, spark.radius, spark.prerequisite)

    assert collector.(at_spark) == owner
    assert collector.(state) == nil
    assert collector.(put_in(at_spark.entities[owner].health, 0)) == nil
    assert collector.(put_in(at_spark.player_info[owner].auras, %{})) == nil
  end

  defp trap(spell4_id) do
    [row | _] = for e <- Store.get_spell4_effects(spell4_id), e.effectType == Traps.type(), do: e
    Traps.trap(row, %{position: @pos}, %{guid: 1}, %{id: spell4_id})
  end

  # The AMP's augment spell, put on as `Zone.SpecHooks` puts it.
  defp amp_on(zone, guid) do
    send(GenServer.whereis(via(zone)), {:spec_auras, guid, [], [@amp_spell]})
    eventually(fn -> amp_aura(zone_state(zone), guid) end, 5_000, "the AMP is not on the player")
  end

  defp amp_aura(state, guid) do
    (Map.get(state.player_info[guid], :auras) || %{})
    |> Enum.find(fn {_id, aura} -> aura.spell4_id == @amp_spell and is_map(aura[:proc]) end)
  end

  # The AMP's 10% made certain.
  defp always_proc(zone, guid) do
    :sys.replace_state(via(zone), fn state ->
      {id, _aura} = amp_aura(state, guid)
      put_in(state, [:player_info, guid, :auras, id, :proc, :chance], 1.0)
    end)
  end

  defp spawn_foe(ctx) do
    foe = spawn_creature(ctx.world_id, @foe_pos, health: 50_000_000, level: 50)
    :ok = Instance.update_creature(ctx.zone, foe, &Map.put(&1, :script_flags, %{passive: true}))
    foe
  end

  # The spark's own spell at the foe, as the AMP's proc casts it.
  defp drop(zone, owner, foe, count) do
    Instance.cast_spell(zone, owner, %{
      spell4_id: @spark,
      target_id: foe,
      user_initiated: false
    })

    eventually(fn -> length(sparks(zone)) == count end, 3_000, "spark #{count} was not placed")
  end

  defp sparks(zone), do: zone |> zone_state() |> ZoneTraps.traps() |> Map.to_list()

  defp power(zone, guid), do: zone_state(zone).player_info[guid].vitals[@suit_power]

  # Suit Power at `value`, its regeneration off.
  defp set_power(zone, guid, value) do
    :sys.replace_state(via(zone), fn state ->
      state
      |> put_in([:player_info, guid, :vitals, @suit_power], value)
      |> put_in([:player_info, guid, :properties, Vital.regen_property(@suit_power)], 0.0)
    end)
  end

  # How many casts of the restoring spell a client was shown.
  defp restores(packets),
    do:
      Enum.count(packets, fn {op, data} ->
        op == :server_spell_start and AmpWire.start_spell(data) == @restore
      end)

  defp via({world, instance}), do: Instance.via_tuple(world, instance)
end
