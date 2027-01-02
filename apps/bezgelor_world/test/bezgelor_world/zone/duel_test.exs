defmodule BezgelorWorld.Zone.DuelTest do
  @moduledoc """
  Duels in a zone instance: challenge, accept, countdown, fight to 1 HP (real
  casts), who can hurt whom, the area, leaving, refusals and the ignore
  setting. Every packet a player receives is checked against the client's
  parser when the oracle is available.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.{Entity, EntityId, Telegraph}
  alias BezgelorProtocol.ClientOracle
  alias BezgelorWorld.Duel.MemoryStore
  alias BezgelorWorld.Social.{Friends, Presence, Tables}
  alias BezgelorWorld.Zone.{Duels, Instance, InstanceSupervisor}

  @pos {500.0, 10.0, 500.0}
  @yaw 0.75
  @a EntityId.player(201)
  @b EntityId.player(202)
  @c EntityId.player(203)

  setup do
    world_id = 950_000 + System.unique_integer([:positive])

    {:ok, pid} =
      InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Duel Test"})

    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    MemoryStore.subscribe()
    {:ok, zone: {world_id, 1}, pid: pid}
  end

  # A "connection" forwarding each packet as {:sent, who, opcode, data}, checked by the client.
  defp connection(who) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} ->
            if ClientOracle.available?() and opcode in duel_opcodes() do
              assert :ok == ClientOracle.accepts?(opcode, data)
            end

            send(test, {:sent, who, opcode, data})

          _ ->
            :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp duel_opcodes,
    do: [
      :server_duel_challenge,
      :server_duel_countdown,
      :server_duel_start,
      :server_duel_result,
      :server_duel_failure,
      :server_duel_left_area,
      :server_duel_cancel_warning
    ]

  # A in the middle facing B (2 units in front), C a few units away. Same faction.
  defp enter(zone, guid, position, character \\ %{}) do
    id = guid - 0x2000_0000

    entity = %Entity{
      guid: guid,
      type: :player,
      name: "P#{id}",
      level: 3,
      position: position,
      rotation: {@yaw, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    # No deflect (rating 33, base chance 101): a player's base 5% made one of the two punches the
    # duel needs to land miss in about one run in ten (bez-krj).
    entity = Map.put(entity, :properties, %{33 => 0.0, 101 => 0.0})

    character =
      Map.merge(
        %{
          id: id,
          name: "P#{id}",
          race: 1,
          sex: 0,
          class: 1,
          level: 3,
          faction_id: 167,
          flags: 0,
          world_zone_id: nil
        },
        character
      )

    :ok = Instance.enter(zone, entity, character, connection(guid))
    guid
  end

  defp front(distance), do: Telegraph.point_for_telegraph(@pos, @yaw + :math.pi() / 2, distance)

  defp three(zone) do
    enter(zone, @a, @pos)
    enter(zone, @b, front(2.0))
    enter(zone, @c, front(4.0))
    flush()
  end

  defp flush do
    receive do
      {:sent, _, _, _} -> flush()
    after
      100 -> :ok
    end
  end

  defp health(zone, guid), do: elem(Instance.get_entity(zone, guid), 1).health
  defp set_health(zone, guid, h), do: Instance.update_entity(zone, guid, &%{&1 | health: h})

  defp duel_id(pid, guid), do: Duels.duel_of(:sys.get_state(pid).duels, guid).id

  # A punches (the unarmed default attack) its target.
  defp punch(zone, attacker, target) do
    Instance.set_target(zone, attacker, target)
    Instance.default_attack(zone, attacker)
    # Let the swing land (and the global cooldown pass for the next one).
    Process.sleep(1_100)
  end

  defp challenge_and_start(zone, pid) do
    Instance.set_target(zone, @a, @b)
    Instance.duel(zone, @a, :initiate)
    assert_receive {:sent, @b, :server_duel_challenge, <<@a::little-32, @b::little-32>>}, 5_000
    Instance.duel(zone, @b, :accept)
    assert_receive {:sent, @a, :server_duel_countdown, _}, 5_000
    # (the countdown timer is GameFormula 896's 5 s; fire it now)
    send(pid, {:duel_timer, duel_id(pid, @a), :countdown})
    assert_receive {:sent, @a, :server_duel_start, _}, 5_000
    assert_receive {:sent, @b, :server_duel_start, _}, 5_000
    flush()
  end

  test "players can't hurt each other outside a duel", %{zone: zone} do
    three(zone)
    punch(zone, @a, @b)
    punch(zone, @c, @a)
    assert health(zone, @b) == 600
    assert health(zone, @a) == 600
    refute_received {:sent, _, :server_player_health_update, _}
  end

  test "challenge, accept, countdown, fight to 1 HP, result; the loser lives", %{
    zone: zone,
    pid: pid
  } do
    three(zone)

    Instance.set_target(zone, @a, @b)
    Instance.duel(zone, @a, :initiate)
    challenge = <<@a::little-32, @b::little-32>>
    assert_receive {:sent, @a, :server_duel_challenge, ^challenge}, 5_000
    assert_receive {:sent, @b, :server_duel_challenge, ^challenge}, 5_000
    # C is nearby: the client prints "P201 has challenged P202 to a duel."
    assert_receive {:sent, @c, :server_duel_challenge, ^challenge}, 5_000

    Instance.duel(zone, @b, :accept)
    assert_receive {:sent, @a, :server_duel_countdown, ^challenge}, 5_000
    assert_receive {:sent, @b, :server_duel_countdown, ^challenge}, 5_000
    refute_receive {:sent, @c, :server_duel_countdown, _}, 100
    # The duel flag (a Simple entity, Exile Duel Flag) for everyone.
    assert_receive {:sent, @c, :server_entity_create, <<flag::little-32, 10, _::binary>>}, 5_000

    # No blows during the countdown.
    punch(zone, @a, @b)
    assert health(zone, @b) == 600

    send(pid, {:duel_timer, duel_id(pid, @a), :countdown})
    assert_receive {:sent, @a, :server_duel_start, ^challenge}, 5_000
    assert_receive {:sent, @b, :server_duel_start, ^challenge}, 5_000
    refute_receive {:sent, @c, :server_duel_start, _}, 100

    # Duellists are in combat (no out-of-combat regeneration).
    assert_receive {:sent, @c, :server_unit_entered_combat, _}, 1_000

    # A's punches hurt B now. The blow lands at the swing's Hit, 467 ms after the Go for this
    # Human Warrior's punch (Spell.HitTiming), which a loaded run can push past punch/3's wait.
    punch(zone, @a, @b)
    BezgelorWorld.TestHelpers.wait_until(fn -> health(zone, @b) < 600 end, 3_000)
    hurt = health(zone, @b)

    # Outsiders still can't hurt either duellist.
    punch(zone, @c, @a)
    punch(zone, @c, @b)
    assert health(zone, @a) == 600
    assert health(zone, @b) == hurt

    # A blow that would kill leaves B at 1 HP and wins the duel.
    set_health(zone, @b, 3)
    flush()
    punch(zone, @a, @b)
    # (B was told 1 HP; out of the duel it regenerates again, so read the packet)
    assert_receive {:sent, @b, :server_player_health_update,
                    <<@b::little-32, 1::little-32, _::binary>>},
                   5_000

    assert health(zone, @b) > 0
    assert_receive {:sent, @a, :server_duel_result, <<@a::little-32, @b::little-32, 0>>}, 5_000
    assert_receive {:sent, @b, :server_duel_result, <<@a::little-32, @b::little-32, 0>>}, 5_000
    assert_receive {:sent, @c, :server_duel_result, <<@a::little-32, @b::little-32, 0>>}, 5_000
    refute_received {:sent, _, :server_entity_death_state, _}

    # The flag goes; the history has it.
    assert_receive {:sent, @c, :server_entity_destroy, <<^flag::little-32, _::bits>>}, 5_000

    assert_receive {:duel_recorded,
                    %{
                      winner_id: 201,
                      loser_id: 202,
                      reason: "defeated",
                      cause: "defeated",
                      challenger_id: 201
                    }},
                   5_000

    # Over: no more blows between them.
    assert Duels.list(:sys.get_state(pid).duels) == []
    flush()
    punch(zone, @a, @b)
    refute_received {:sent, @b, :server_combat_log, _}
    assert health(zone, @b) > 1
  end

  # The zone's creature tick (250 ms) used to be the only thing that updated the
  # set of players in combat, so a duel that had just ended still counted both
  # players as in combat: an immediate rematch was refused (player_in_combat)
  # and the clients were told they left combat a quarter second late.
  test "the duellists leave combat the moment the duel ends: a rematch is not refused", %{
    zone: zone,
    pid: pid
  } do
    three(zone)
    challenge_and_start(zone, pid)
    assert MapSet.subset?(MapSet.new([@a, @b]), :sys.get_state(pid).players_in_combat)

    Instance.duel(zone, @b, :forfeit)
    assert_receive {:sent, @a, :server_duel_result, <<@a::little-32, @b::little-32, 2>>}, 5_000

    # Right now, not on the next tick.
    refute MapSet.member?(:sys.get_state(pid).players_in_combat, @a)
    refute MapSet.member?(:sys.get_state(pid).players_in_combat, @b)
    # ... and the clients are told at once (ServerUnitEnteredCombat, in_combat bit 0).
    assert_receive {:sent, @c, :server_unit_entered_combat, <<@a::little-32, flags, _::binary>>},
                   1_000

    assert Bitwise.band(flags, 1) == 0

    flush()
    Instance.set_target(zone, @a, @b)
    Instance.duel(zone, @a, :initiate)
    assert_receive {:sent, @b, :server_duel_challenge, <<@a::little-32, @b::little-32>>}, 5_000
    refute_received {:sent, @a, :server_duel_failure, _}
  end

  test "leaving the area warns, coming back clears it, staying out forfeits", %{
    zone: zone,
    pid: pid
  } do
    three(zone)
    challenge_and_start(zone, pid)
    {x, y, z} = @pos

    Instance.player_moved(zone, @a, {x + 80.0, y, z}, nil)
    assert_receive {:sent, @a, :server_duel_left_area, <<>>}, 5_000
    Instance.player_moved(zone, @a, {x + 1.0, y, z}, nil)
    assert_receive {:sent, @a, :server_duel_cancel_warning, <<>>}, 5_000

    Instance.player_moved(zone, @a, {x + 80.0, y, z}, nil)
    assert_receive {:sent, @a, :server_duel_left_area, <<>>}, 5_000
    # (GameFormula 953's 10 s; fire it now)
    send(pid, {:duel_timer, duel_id(pid, @a), {:left_area, @a}})
    assert_receive {:sent, @b, :server_duel_result, <<@b::little-32, @a::little-32, 1>>}, 5_000
    assert_receive {:duel_recorded, %{winner_id: 202, loser_id: 201, reason: "left_area"}}, 5_000
  end

  test "forfeit, and logging out mid-duel, hand the win over", %{zone: zone, pid: pid} do
    three(zone)
    challenge_and_start(zone, pid)
    Instance.duel(zone, @b, :forfeit)
    assert_receive {:sent, @a, :server_duel_result, <<@a::little-32, @b::little-32, 2>>}, 5_000

    Process.sleep(50)
    challenge_and_start(zone, pid)
    {:ok, _} = Instance.leave(zone, @a)
    assert_receive {:sent, @b, :server_duel_result, <<@b::little-32, @a::little-32, 3>>}, 5_000

    assert_receive {:duel_recorded, %{reason: "forfeit_other", cause: "logout", winner_id: 202}},
                   5_000
  end

  test "teleporting away forfeits", %{zone: zone, pid: pid} do
    three(zone)
    challenge_and_start(zone, pid)
    {:ok, _entity, _cooldowns} = Instance.transfer_out(zone, @b)
    # The teleporting client is told too, before it goes.
    assert_receive {:sent, @b, :server_duel_result, <<@a::little-32, @b::little-32, 3>>}, 5_000
    assert_receive {:sent, @a, :server_duel_result, <<@a::little-32, @b::little-32, 3>>}, 5_000
    assert_receive {:duel_recorded, %{cause: "teleport", winner_id: 201}}, 5_000
  end

  # WorldZone 799 The Gambler's Ruin: pvpRules 3 (Sanctuary).
  @sanctuary 799

  test "a sanctuary: no challenges there, and walking into one forfeits", %{zone: zone, pid: pid} do
    three(zone)
    Instance.zone_entered(zone, @b, @sanctuary)
    Instance.set_target(zone, @a, @b)
    Instance.duel(zone, @a, :initiate)
    assert_receive {:sent, @a, :server_duel_failure, <<14>>}, 5_000

    Instance.zone_entered(zone, @b, 647)
    challenge_and_start(zone, pid)
    Instance.zone_entered(zone, @a, @sanctuary)
    assert_receive {:sent, @a, :server_duel_result, <<@b::little-32, @a::little-32, 3>>}, 5_000
    assert_receive {:duel_recorded, %{cause: "sanctuary"}}, 5_000
  end

  test "a challenged player walking into a sanctuary declines", %{zone: zone} do
    three(zone)
    Instance.set_target(zone, @a, @b)
    Instance.duel(zone, @a, :initiate)
    assert_receive {:sent, @b, :server_duel_challenge, _}, 5_000
    Instance.zone_entered(zone, @b, @sanctuary)
    assert_receive {:sent, @b, :server_duel_result, <<@a::little-32, @b::little-32, 4>>}, 5_000
  end

  test "decline: reason 4 to both, nothing recorded", %{zone: zone} do
    three(zone)
    Instance.set_target(zone, @a, @b)
    Instance.duel(zone, @a, :initiate)
    assert_receive {:sent, @b, :server_duel_challenge, _}, 5_000
    Instance.duel(zone, @b, :decline)
    assert_receive {:sent, @a, :server_duel_result, <<@a::little-32, @b::little-32, 4>>}, 5_000
    assert_receive {:sent, @b, :server_duel_result, <<@a::little-32, @b::little-32, 4>>}, 5_000
    refute_receive {:sent, @c, :server_duel_result, _}, 100
    refute_received {:duel_recorded, _}
  end

  test "refusals: no target, far away, ignoring duel requests, already challenged", %{zone: zone} do
    three(zone)
    {x, y, z} = @pos

    # No target / a player not in this zone: Invalid duel target (12).
    Instance.duel(zone, @a, :initiate)
    assert_receive {:sent, @a, :server_duel_failure, <<12>>}, 5_000
    Instance.set_target(zone, @a, EntityId.player(999))
    Instance.duel(zone, @a, :initiate)
    assert_receive {:sent, @a, :server_duel_failure, <<12>>}, 5_000

    # B ignores duel requests: 15 ("That player isn't interested...").
    Instance.duel(zone, @b, {:ignore, true})
    Instance.set_target(zone, @a, @b)
    Instance.duel(zone, @a, :initiate)
    assert_receive {:sent, @a, :server_duel_failure, <<15>>}, 5_000
    refute_received {:sent, @b, :server_duel_challenge, _}
    Instance.duel(zone, @b, {:ignore, false})

    # C walks off: too far (8).
    Instance.player_moved(zone, @c, {x + 100.0, y, z}, nil)
    Instance.set_target(zone, @a, @c)
    Instance.duel(zone, @a, :initiate)
    assert_receive {:sent, @a, :server_duel_failure, <<8>>}, 5_000

    # A challenges B; C can't challenge B now (2), nor can A challenge again (1).
    Instance.set_target(zone, @a, @b)
    Instance.duel(zone, @a, :initiate)
    assert_receive {:sent, @b, :server_duel_challenge, _}, 5_000
    Instance.player_moved(zone, @c, front(4.0), nil)
    Instance.set_target(zone, @c, @b)
    Instance.duel(zone, @c, :initiate)
    assert_receive {:sent, @c, :server_duel_failure, <<2>>}, 5_000
    Instance.duel(zone, @a, :initiate)
    assert_receive {:sent, @a, :server_duel_failure, <<1>>}, 5_000
  end

  test "a player who ignores the challenger can't be challenged (11), the other way round they can",
       %{zone: zone} do
    three(zone)
    # Their arrival loads their friend lists, which replaces what stands in the table.
    Presence.sync()
    Friends.sync()

    # B has A on the ignore list (the mirror of an online player's list, see `Social.Tables`).
    relations = Tables.table(:relations)
    row = {202, 201}
    :ets.insert(relations, {row, 1, 1})
    on_exit(fn -> :ets.delete(relations, row) end)

    Instance.set_target(zone, @a, @b)
    Instance.duel(zone, @a, :initiate)
    assert_receive {:sent, @a, :server_duel_failure, <<11>>}, 5_000
    refute_received {:sent, @b, :server_duel_challenge, _}

    # A friend entry is no ignore entry; and the ignoring player may still challenge.
    :ets.insert(relations, {row, 0, 1})
    Instance.duel(zone, @a, :initiate)
    assert_receive {:sent, @b, :server_duel_challenge, _}, 5_000
    Instance.duel(zone, @b, :decline)
    assert_receive {:sent, @b, :server_duel_result, _}, 5_000

    :ets.insert(relations, {row, 1, 1})
    Instance.set_target(zone, @b, @a)
    Instance.duel(zone, @b, :initiate)
    assert_receive {:sent, @a, :server_duel_challenge, _}, 5_000
  end

  test "a different faction can't be challenged (9)", %{zone: zone} do
    enter(zone, @a, @pos)
    enter(zone, @b, front(2.0), %{faction_id: 166})
    Instance.set_target(zone, @a, @b)
    Instance.duel(zone, @a, :initiate)
    assert_receive {:sent, @a, :server_duel_failure, <<9>>}, 5_000
  end

  test "a GM ends a duel: cancelled for both", %{zone: zone, pid: pid} do
    three(zone)
    challenge_and_start(zone, pid)

    assert [%{phase: :active, challenger: "P201", opponent: "P202"} = d] =
             Instance.duels(pid, :list)

    assert :ok = Instance.duels(pid, {:end, d.id})
    assert_receive {:sent, @a, :server_duel_result, <<_::64, 5>>}, 5_000
    assert_receive {:sent, @b, :server_duel_result, <<_::64, 5>>}, 5_000
    assert_receive {:duel_recorded, %{reason: "cancelled", cause: "gm", winner_id: nil}}, 5_000
    assert :error = Instance.duels(pid, {:end, d.id})
  end
end
