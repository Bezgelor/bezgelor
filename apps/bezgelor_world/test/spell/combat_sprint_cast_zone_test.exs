defmodule BezgelorWorld.Spell.CombatSprintCastZoneTest do
  @moduledoc """
  Casting during a sprint, through a zone (#2306). Relentless Strikes has Spell4Conditions row 43 (0x400: the
  caster must not be sprinting) and is refused with CastResult 314 while the combat sprint (1316) is held; Leap
  has row 1 and is not. The free sprint a player has out of combat refuses nothing.

  The presses are made in the zone's process at the first state the sprint's aura is on (`catch_state/5`), so
  that no Endurance tick or stall ends the sprint before them.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.{Instance, Mobility}

  @id 83
  @relentless_strikes 18_309
  @relentless_strikes_spell 32_078
  @leap 18_359
  @whirlwind 19_778
  @kinetic_energy 6
  @sprint 1316
  @free_sprint 80_529
  @cannot_be_sprinting 314

  setup do
    {zone, _world_id} = start_zone()
    guid = enter_player(zone, @id, class: 1, level: 10)
    collect(300)
    {:ok, zone: zone, guid: guid}
  end

  # A request handled at once, in the zone's process.
  defp handle(state, message) do
    {:noreply, state} = Instance.handle_cast(message, state)
    state
  end

  defp press(state, guid, base, extra \\ %{}),
    do:
      handle(
        state,
        {:cast_spell, guid,
         Map.merge(%{spell4_base_id: base, tier: 1, target_id: 0, client_cast_id: 1}, extra)}
      )

  # The sprint key goes down in a fight, before the zone sees that nobody is fighting.
  defp sprint_in_combat({world_id, instance_id}, guid) do
    :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
      state
      |> Map.update!(:players_in_combat, &MapSet.put(&1, guid))
      |> handle({:mobility, guid, {:sprint, true}})
    end)
  end

  defp under?(state, guid, spell4_id) do
    auras = get_in(state, [Access.key(:player_info, %{}), guid]) || %{}
    auras |> Map.get(:auras, %{}) |> Map.values() |> Enum.any?(&(&1.spell4_id == spell4_id))
  end

  # Run `act` on the zone's state as soon as the player is under `sprint`, started by `start`.
  defp while_sprinting(zone, guid, sprint, start, act) do
    {_, reply} =
      catch_state(zone, &under?(&1, guid, sprint), fn _, state -> act.(state) end, start)

    reply
  end

  # `[{spell4_id, cast_result}]` of the refusals.
  defp refusals(packets) do
    for {:server_spell_cast_result, data} <- packets do
      {:ok, _id, reader} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, spell4_id, reader} = PacketReader.read_bits(reader, 18)
      {:ok, result, _reader} = PacketReader.read_bits(reader, 9)
      {spell4_id, result}
    end
  end

  # Is a ServerSpellStart of `spell4_id` received before `timeout`?
  defp started?(spell4_id, timeout) do
    receive do
      {:sent, @id, :server_spell_start, data} ->
        {:ok, _id, reader} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, id, _reader} = PacketReader.read_bits(reader, 18)
        id == spell4_id or started?(spell4_id, timeout)
    after
      timeout -> false
    end
  end

  test "an ability is refused during the combat sprint", %{zone: zone, guid: guid} do
    while_sprinting(zone, guid, @sprint, fn -> sprint_in_combat(zone, guid) end, fn state ->
      {:ok, press(state, guid, @relentless_strikes)}
    end)

    assert {@relentless_strikes_spell, @cannot_be_sprinting} in refusals(collect(500)),
           "Relentless Strikes was not refused with CasterCannotBeSprinting"
  end

  test "Leap is not refused during it", %{zone: zone, guid: guid} do
    while_sprinting(zone, guid, @sprint, fn -> sprint_in_combat(zone, guid) end, fn state ->
      {:ok, press(state, guid, @leap)}
    end)

    refute Enum.any?(refusals(collect(500)), &match?({_, @cannot_be_sprinting}, &1))
  end

  test "letting go of the sprint key allows the ability at once", %{zone: zone, guid: guid} do
    while_sprinting(zone, guid, @sprint, fn -> sprint_in_combat(zone, guid) end, fn state ->
      {:ok,
       state |> handle({:mobility, guid, {:sprint, false}}) |> press(guid, @relentless_strikes)}
    end)

    assert started?(@relentless_strikes_spell, 5_000)
  end

  test "an ability key held through the sprint casts when the sprint ends", %{
    zone: zone,
    guid: guid
  } do
    while_sprinting(zone, guid, @sprint, fn -> sprint_in_combat(zone, guid) end, fn state ->
      state = press(state, guid, @relentless_strikes, %{hold: true})
      {:ok, handle(state, {:mobility, guid, {:sprint, false}})}
    end)

    assert started?(@relentless_strikes_spell, 5_000), "the held key never cast after the sprint"
    Instance.release_spell(zone, guid, @relentless_strikes)
  end

  test "the free sprint out of combat refuses nothing", %{zone: zone, guid: guid} do
    start = fn -> Instance.mobility(zone, guid, {:move_speed, Mobility.sprint()}) end

    while_sprinting(zone, guid, @free_sprint, start, fn state ->
      {:ok, press(state, guid, @relentless_strikes)}
    end)

    assert started?(@relentless_strikes_spell, 5_000)
  end

  # Sprint 1316's SpellCounter row (136625, aimed at its caster), as a dash's.
  test "starting the combat sprint ends a channel under way", %{zone: zone, guid: guid} do
    channeling? = fn state ->
      Enum.any?(state.player_info[guid].caster.pending, fn {_id, cast} ->
        cast.spell4.base_spell_id == @whirlwind
      end)
    end

    start = fn ->
      {world_id, instance_id} = zone

      :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
        state =
          state
          |> put_in([Access.key(:player_info), guid, :vitals, @kinetic_energy], 1000.0)
          |> press(guid, @whirlwind)

        assert channeling?.(state), "Whirlwind did not start"

        state
        |> Map.update!(:players_in_combat, &MapSet.put(&1, guid))
        |> handle({:mobility, guid, {:sprint, true}})
      end)
    end

    refute while_sprinting(zone, guid, @sprint, start, &{channeling?.(&1), &1}),
           "Whirlwind went on into the combat sprint"
  end
end
