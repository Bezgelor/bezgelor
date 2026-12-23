defmodule BezgelorWorld.Scripts.RavagerDrumTest do
  @moduledoc """
  Issue #1376 (player reports 415, 2278), "Defeating the Ravager" (4732, Whimflower Grove in Galeras): the Ravager
  (17355) stood beside the Vishal Thun Ritual Drum (17341) before anybody beat it, and the drum called nothing.

  The drum calls it now (`Scripts.RavagerDrum`). It is there for whoever is on the step: a second player joins the
  fight or calls the next one, and after a lost fight it goes, so that the drum can call it again.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.RavagerDrum

  @quest 4732
  @drum 17_341
  @ravager 17_355
  @drum_at {6083.425, -898.8062, -2237.872}
  @place {6080.103, -898.4005, -2237.839}
  @away {6280.0, -898.4, -2237.8}
  @drum_spell 63_703

  setup do
    ids = for _ <- 1..2, do: 78_000 + System.unique_integer([:positive])
    for id <- ids, do: MemoryStore.reset(id)
    on_exit(fn -> for id <- ids, do: MemoryStore.reset(id) end)
    {:ok, ids: ids}
  end

  describe "in Galeras" do
    setup do
      scripts = for {module, args} <- Registry.lookup(:map, 51), do: {:map, :all, module, args}

      {:ok,
       zone:
         start_zone(
           world_id: 51,
           instance_id: 851_000 + System.unique_integer([:positive]),
           scripts: scripts,
           load_timeout: 60_000
         )}
    end

    test "nobody stands at the drum until a player on the step beats it", %{
      zone: zone,
      ids: [id, _]
    } do
      player = enter_on_step(zone, id)
      assert ravagers(zone) == []

      assert [%{entity: %{guid: drum}}] = creatures_of(zone, @drum, @drum_at, 1.0)
      Instance.activate_unit(zone, player, drum)

      {:ok, cast_id, _} =
        await_spell_start(@drum_spell, 5_000) |> PacketReader.new() |> PacketReader.read_uint32()

      Instance.client_side_interaction(zone, player, cast_id, 3)
      Instance.client_side_interaction(zone, player, cast_id, 1)

      assert %{entity: %{guid: ravager}} = eventually(fn -> List.first(ravagers(zone)) end, 5_000)
      assert eventually(fn -> fighting?(zone, ravager) end, 3_000), "the Ravager doesn't attack"

      damage(zone, ravager, player, 10_000_000)
      assert eventually(fn -> match?(%{state: 2, objectives: [1]}, quest(id)) end, 3_000)
    end
  end

  describe "the drum" do
    setup do
      zone = start_zone(scripts: [{:map, :all, RavagerDrum, nil}])
      %{id: script_id} = script(zone, "RavagerDrum")
      hold_timers(zone, script_id)
      {:ok, zone: zone}
    end

    test "calls one Ravager at a time, and the next as soon as that is dead", %{
      zone: zone,
      ids: [a, b]
    } do
      first = enter_on_step(zone, a)
      beat(zone, first)
      assert [%{entity: %{guid: ravager}}] = ravagers(zone)

      # A second player finds it there, and the drum brings no other.
      second = enter_on_step(zone, b)
      beat(zone, second)
      assert [%{entity: %{guid: ^ravager}}] = ravagers(zone)

      # Killed by the first alone, it is there again for the second at the next beat.
      damage(zone, ravager, first, 10_000_000)
      assert eventually(fn -> match?(%{state: 2}, quest(a)) end, 3_000)
      assert ravagers(zone) == []

      # (the second player had no part in that kill)
      assert %{state: 1} = quest(b)
      beat(zone, second)
      assert [%{entity: %{guid: next}}] = ravagers(zone)
      assert next != ravager
      damage(zone, next, second, 10_000_000)
      assert eventually(fn -> match?(%{state: 2}, quest(b)) end, 3_000)
      assert script_errors(zone) == []
    end

    test "after a lost fight the Ravager goes, and the drum calls it again", %{
      zone: zone,
      ids: [id, _]
    } do
      player = enter_on_step(zone, id)
      beat(zone, player)
      assert [%{entity: %{guid: ravager}}] = ravagers(zone)
      assert fighting?(zone, ravager)

      # While the player fights or stands near, it stays.
      check(zone)
      assert [%{entity: %{guid: ^ravager}}] = ravagers(zone)

      Instance.player_moved(zone, player, @away, nil)

      assert eventually(
               fn ->
                 check(zone)
                 ravagers(zone) == []
               end,
               20_000
             ),
             "the Ravager stays with nobody there"

      Instance.player_moved(zone, player, @drum_at, nil)
      beat(zone, player)
      assert [%{entity: %{guid: again}}] = ravagers(zone)
      assert again != ravager
      assert script_errors(zone) == []
    end

    test "calls nothing for a player who isn't on the step", %{zone: zone, ids: [without, done]} do
      beat(zone, enter_at_drum(zone, without))

      MemoryStore.save_quest(done, %{id: @quest, state: 2, flags: 0, objectives: [1], reset: nil})
      beat(zone, enter_at_drum(zone, done))

      assert ravagers(zone) == []
      assert script_errors(zone) == []
    end
  end

  defp enter_on_step(zone, id) do
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 0, objectives: [0], reset: nil})
    enter_at_drum(zone, id)
  end

  defp enter_at_drum(zone, id) do
    enter(zone, connection(),
      id: id,
      position: @drum_at,
      character: %{level: 20},
      health: 1_000_000
    )
  end

  # The drum's window succeeded (`on_activate`); the trigger returns when the script has run.
  defp beat(zone, player),
    do:
      trigger(zone, "RavagerDrum", :on_activate, [
        %{guid: player},
        %{creature_id: @drum},
        :activate
      ])

  defp check(zone), do: trigger(zone, "RavagerDrum", :on_timer, [:check, nil])

  defp ravagers(zone) do
    zone
    |> creatures_of(@ravager, @place, 100.0)
    |> Enum.filter(&(&1.ai.state != :dead and &1.entity.health > 0))
  end

  defp fighting?(zone, guid),
    do: match?(%{ai: %{state: :combat}}, Instance.get_creature(zone, guid))

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])
end
