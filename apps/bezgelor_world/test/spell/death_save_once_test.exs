defmodule BezgelorWorld.Spell.DeathSaveOnceTest do
  @moduledoc """
  Blows that would kill in the same moment set a death save (DelayDeath, Spell4Effects type 121) off once. The save's
  spell and the marker of its cooldown each run on a later message of the zone, and To the Pain (59176) has no hold time:
  two blows before its spell ran cast it twice, and half of the maximum health twice is a full heal (a client test at
  five Holo Assailants: 100 % once, 50 % the next time).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 180_000

  @max 10_000
  @to_the_pain 59_176
  @heal_entry 12
  @delay_death_entry 10

  # {spell with the DelayDeath, class, its cooldown's marker (nil: none), its hold in ms}
  @saves [
    {@to_the_pain, 1, 41_138, 0},
    {41_079, 5, 43_435, 3_000},
    {43_203, 2, 43_272, 4_000},
    {61_172, 7, 61_173, 2_000},
    {82_737, 2, 82_748, 3_000},
    {40_868, 7, 43_931, 0}
  ]

  setup do
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp pid({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  # A player of `class` with the save on, as the AMP puts it on.
  defp holder(zone, id, class, spell4_id) do
    player = enter_player(zone, id, class: class, level: 50, health: @max)
    cast(zone, player, {:spell4, spell4_id}, player)

    eventually(fn ->
      Enum.any?(zone_state(zone).player_info[player][:auras] || %{}, fn {_, a} ->
        a.spell4_id == spell4_id
      end)
    end)

    flush_sent()
    player
  end

  # `n` killing blows that wait in the zone's mailbox together.
  defp blows(zone, player, n) do
    zone_pid = pid(zone)
    :ok = :sys.suspend(zone_pid)
    for _ <- 1..n, do: Task.start(fn -> Instance.death_admin(zone, player, :kill) end)

    eventually(fn -> Process.info(zone_pid, :message_queue_len) |> elem(1) >= n end)
    :ok = :sys.resume(zone_pid)
  end

  defp entity(zone, player) do
    {:ok, entity} = Instance.get_entity(zone, player)
    entity
  end

  # How many combat log entries of `type` (the low 6 bits of the first byte) the player was sent.
  defp entries(packets, type),
    do: Enum.count(packets, &match?({:server_combat_log, <<_::2, ^type::6, _::binary>>}, &1))

  for n <- [1, 2, 3] do
    test "To the Pain gives half of the maximum health, once, for #{n} killing blow(s) in one moment",
         %{zone: zone} do
      player = holder(zone, 9_300 + unquote(n), 1, @to_the_pain)
      blows(zone, player, unquote(n))
      packets = collect(900, 9_300 + unquote(n))

      assert entries(packets, @delay_death_entry) == 1, "the save went off more than once"
      assert entries(packets, @heal_entry) == 1, "the heal was given more than once"
      # (1 left by the blow, and regeneration, 50 a tick, until the drain stops it)
      assert entity(zone, player).health in 5_001..5_300
    end
  end

  test "the killing hits of five Holo Assailants in one moment set To the Pain off once", %{
    zone: zone,
    world_id: world_id
  } do
    player = holder(zone, 9_310, 1, @to_the_pain)

    foes =
      for id <- 65_803..65_807 do
        at = {1_002.0 - rem(id, 5), 10.0, 1_002.0}
        spawn_creature(world_id, at, creature_id: id, level: 50, health: 1_000_000, luck: false)
      end

    :ok = Instance.update_entity(zone, player, &%{&1 | health: 5})
    flush_sent()

    # Each hits for more than is left: the auto-attack of a humanoid with a one-handed weapon.
    for foe <- foes do
      request = %{
        spell4_id: 5_960,
        target_id: player,
        target_position: {1_000.0, 10.0, 1_000.0},
        user_initiated: false
      }

      send(pid(zone), {:creature_delayed_cast, foe, request})
    end

    packets = collect(1_200, 9_310)

    assert entries(packets, @delay_death_entry) == 1,
           "the save went off #{entries(packets, @delay_death_entry)} times"

    assert entries(packets, @heal_entry) == 1
  end

  for {{spell4_id, class, _marker, _hold}, i} <- Enum.with_index(@saves) do
    test "Spell4 #{spell4_id} goes off once for three killing blows in one moment", %{zone: zone} do
      player = holder(zone, 9_320 + unquote(i), unquote(class), unquote(spell4_id))
      blows(zone, player, 3)
      assert entries(collect(900, 9_320 + unquote(i)), @delay_death_entry) == 1
      assert entity(zone, player).health > 0
    end
  end

  # A blow after the save's spell, while the marker of its cooldown is still on its way.
  for {{spell4_id, class, marker, hold}, i} <- Enum.with_index(@saves) do
    test "Spell4 #{spell4_id} does not save a second time before its marker #{marker} is up", %{
      zone: zone
    } do
      player = holder(zone, 9_340 + unquote(i), unquote(class), unquote(spell4_id))
      blows(zone, player, 1)
      Process.sleep(unquote(hold) + 250)

      :sys.replace_state(pid(zone), fn state ->
        update_in(
          state.player_info[player].auras,
          &Map.reject(&1, fn {_, a} -> a.spell4_id == unquote(marker) end)
        )
      end)

      Instance.death_admin(zone, player, :kill)
      assert entity(zone, player).health == 0, "saved twice"
    end
  end
end
