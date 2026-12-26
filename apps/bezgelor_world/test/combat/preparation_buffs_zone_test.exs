defmodule BezgelorWorld.Combat.PreparationBuffsZoneTest do
  @moduledoc """
  The Preparation buff in a real zone instance: the channel's end puts it on the Stalker, and
  its two effects reach the rolls of the hits it lands and takes. The rolls themselves are in
  `test/spell/preparation_buffs_test.exs`; here the buff's chance is set to 100% once it is on,
  so nothing depends on luck.
  """
  use BezgelorDb.DataCase

  import Bitwise
  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Spell.{ForcedAction, Vital}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @preparation_t0 50_184
  @buff_t0 50_237
  @impale 38_779
  # ClientDash direction.
  @forward 1
  @critical 1
  # CombatLogDamage, CombatLogDeflect.
  @log_damage 3
  @log_deflect 17

  defp auras(zone, player), do: Map.get(zone_state(zone).player_info[player], :auras, %{})

  defp rolls(zone, player),
    do: ForcedAction.extra_rolls(auras(zone, player), System.monotonic_time(:millisecond))

  defp prepared_stalker(id) do
    packet_log()
    {zone, world_id} = start_zone()

    player =
      enter_player(zone, id, class: 5, level: 15, position: @pos, yaw: 0.0, health: 1_000_000)

    cast(zone, player, {:spell4, @preparation_t0})
    eventually(fn -> map_size(rolls(zone, player)) == 2 end, 5_000, "the buff never came")
    {zone, world_id, player}
  end

  # The Preparation buff with a certain roll, for a minute; no roll of the player's own.
  defp make_certain({world_id, instance}, player, kind) do
    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(state.player_info[player].auras, fn auras ->
        Map.new(auras, fn
          {id, %{forced_action: {:extra_roll, ^kind, _}} = aura} ->
            until = System.monotonic_time(:millisecond) + 60_000
            {id, %{aura | forced_action: {:extra_roll, kind, 1.0}, expires_at: until}}

          other ->
            other
        end)
      end)
    end)
  end

  test "the end of the channel puts the buff on the Stalker for its 4 s" do
    {zone, _world, player} = prepared_stalker(20)
    %{crit: crit, deflect: deflect} = rolls(zone, player)
    assert_in_delta crit, 0.08, 0.0001
    assert_in_delta deflect, 0.08, 0.0001

    eventually(
      fn -> not Enum.any?(auras(zone, player), fn {_, a} -> a.spell4_id == @buff_t0 end) end,
      6_000,
      "the buff never ended"
    )
  end

  defp channelling?(zone, player) do
    Enum.any?(zone_state(zone).player_info[player].caster.pending, fn {_id, cast} ->
      cast.spell4.id == @preparation_t0
    end)
  end

  for {name, how} <- [
        {"stopping the cast", :stop},
        {"pressing Impale", :impale},
        {"a dash", :dash}
      ] do
    test "#{name} ends the channel early and puts the buff on the Stalker" do
      packet_log()
      {zone, _world_id} = start_zone()

      player =
        enter_player(zone, 23, class: 5, level: 15, position: @pos, yaw: 0.0, health: 1_000_000)

      cast(zone, player, {:spell4, @preparation_t0})
      eventually(fn -> channelling?(zone, player) end, 2_000, "the channel never started")
      assert rolls(zone, player) == %{}

      case unquote(how) do
        :stop ->
          [id] = Map.keys(zone_state(zone).player_info[player].caster.pending)
          Instance.stop_cast(zone, player, id)

        :impale ->
          cast(zone, player, {:spell4, @impale})

        :dash ->
          Instance.mobility(zone, player, {:dash, @forward})
      end

      # Well before the 3 s channel would have ended.
      eventually(fn -> map_size(rolls(zone, player)) == 2 end, 1_000, "the buff never came")
      refute channelling?(zone, player)
    end
  end

  test "a dash without the Dash to pay for it, and sprinting, leave the channel running" do
    packet_log()
    {zone, _world_id} = start_zone()

    player =
      enter_player(zone, 24, class: 5, level: 15, position: @pos, yaw: 0.0, health: 1_000_000)

    {world_id, instance} = zone

    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      put_in(state.player_info[player].vitals[Vital.dash()], 0)
    end)

    cast(zone, player, {:spell4, @preparation_t0})
    eventually(fn -> channelling?(zone, player) end, 2_000, "the channel never started")
    Instance.mobility(zone, player, {:dash, @forward})
    Instance.mobility(zone, player, {:sprint, true})
    assert zone_state(zone).player_info[player].mobility.held
    assert channelling?(zone, player)
    assert rolls(zone, player) == %{}
  end

  test "the additional crit roll reaches the hits the Stalker lands" do
    {zone, world_id, player} = prepared_stalker(21)
    target = spawn_creature(world_id, ahead(@pos, 0.0, 3.0), health: 5_000_000)
    make_certain(zone, player, :crit)
    Instance.set_target(zone, player, target)
    flush_sent()
    Instance.default_attack(zone, player)

    results =
      for {opcode, data} <- collect(2_500, 21),
          result <- results(opcode, data, target),
          do: result

    assert results != []
    assert Enum.all?(results, &(&1 == @critical))
  end

  test "the additional deflect roll reaches the hits the Stalker takes" do
    {zone, world_id, player} = prepared_stalker(22)
    creature = spawn_creature(world_id, ahead(@pos, 0.0, 3.0), health: 5_000_000)
    make_certain(zone, player, :deflect)
    flush_sent()
    # A creature fights once a client has loaded it.
    view(creature, zone_state(zone).player_info[player].connection)
    Instance.creature_enter_combat(zone, creature, player)

    logs =
      for {:server_combat_log, <<first, _::binary>>} <- collect(8_000, 22), do: band(first, 63)

    # It swings about every 2.5 s, and the Stalker does nothing: any damage logged is the creature's.
    assert Enum.count(logs, &(&1 == @log_deflect)) >= 2
    refute @log_damage in logs
  end

  defp results(:server_spell_go, data, target) do
    for %{unit_id: ^target, effects: effects} <- SpellPacketDecode.go(data).targets,
        %{damage: %{combat_result: result}} <- effects,
        do: result
  end

  defp results(:server_spell_effect_result_announce, data, target) do
    case SpellPacketDecode.effect_result_announce(data) do
      %{target_id: ^target, results: results} -> Enum.map(results, & &1.combat_result)
      _ -> []
    end
  end

  defp results(_opcode, _data, _target), do: []
end
