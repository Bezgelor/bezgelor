defmodule BezgelorWorld.StuckTest do
  @moduledoc "`!stuck`: the rules, the destination chain, the cooldown and the chat replies (docs/design/player-commands.md)."
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.BindPoint
  alias BezgelorWorld.Stuck
  alias BezgelorWorld.Stuck.{Chat, Cooldowns}

  @open_world 426
  @exile 167
  @dominion 166

  defp terminal(id, world_id, position, faction \\ 0),
    do: %{id: id, creature_id: id, world_id: world_id, zone_id: 648, position: position, yaw: 0.0, name: "Transmat #{id}", faction: faction}

  describe "check_start/1" do
    test "a healthy player standing around may start" do
      assert :ok = Stuck.check_start(%{world_id: @open_world})
    end

    test "dead, already waiting, in combat" do
      assert {:error, :dead} = Stuck.check_start(%{world_id: @open_world, dead?: true, in_combat?: true})
      assert {:error, :already_waiting} = Stuck.check_start(%{world_id: @open_world, waiting?: true})
      assert {:error, :combat} = Stuck.check_start(%{world_id: @open_world, in_combat?: true})
    end

    test "in an instance it also waits for the whole fight to end; the open world does not" do
      assert {:error, :encounter} = Stuck.check_start(%{world_id: 382, any_combat?: true})
      assert :ok = Stuck.check_start(%{world_id: 382, any_combat?: false})
      assert :ok = Stuck.check_start(%{world_id: @open_world, any_combat?: true})
    end

    test "not in a battleground" do
      pvp = BezgelorData.Instances.all() |> Enum.find(&(&1["kind"] == "pvp"))
      assert {:error, :pvp} = Stuck.check_start(%{world_id: pvp["world_id"]})
    end

    test "the cooldown refuses with the time left" do
      assert {:error, {:cooldown, 90_000}} = Stuck.check_start(%{world_id: @open_world, cooldown_left_ms: 90_000})
      assert :ok = Stuck.check_start(%{world_id: @open_world, cooldown_left_ms: 0})
    end
  end

  describe "check_death/1 (the Stuck window's resurrect)" do
    test "refused where /c stuck is: dead, in combat, in a battleground, or in an instance fight" do
      assert {:error, :dead} = Stuck.check_death(%{world_id: @open_world, dead?: true})
      assert {:error, :combat} = Stuck.check_death(%{world_id: @open_world, in_combat?: true})
      assert {:error, :encounter} = Stuck.check_death(%{world_id: 382, any_combat?: true})
      pvp = BezgelorData.Instances.all() |> Enum.find(&(&1["kind"] == "pvp"))
      assert {:error, :pvp} = Stuck.check_death(%{world_id: pvp["world_id"]})
    end

    test "allowed when calm, and in the open world while others fight; it has no wait or cooldown of its own" do
      assert :ok = Stuck.check_death(%{world_id: @open_world})
      assert :ok = Stuck.check_death(%{world_id: @open_world, any_combat?: true})
      assert :ok = Stuck.check_death(%{world_id: 382, any_combat?: false, cooldown_left_ms: 90_000, waiting?: true})
    end
  end

  test "designed values: about 10 seconds to stand still, 5 minutes between moves" do
    assert Stuck.wait_ms() == 10_000
    assert Stuck.cooldown_ms() == 300_000
    assert Stuck.move_tolerance() > 0
  end

  test "moved? ignores a drift within the tolerance and counts a step" do
    assert Stuck.moved?({0.0, 0.0, 0.0}, {5.0, 0.0, 0.0})
    refute Stuck.moved?({0.0, 0.0, 0.0}, {0.5, 0.2, 0.5})
  end

  describe "destination/1" do
    @here {100.0, 10.0, 100.0}

    test "open world: the nearest Holo-Crypt (here a Transmat Terminal of the world the faction may use)" do
      terminals = [
        terminal(1, @open_world, {5000.0, 0.0, 5000.0}),
        terminal(2, @open_world, {150.0, 10.0, 100.0}),
        terminal(3, @open_world, {110.0, 10.0, 100.0}, 2),
        terminal(4, 999, {101.0, 10.0, 100.0})
      ]

      {:ok, location, kind, label} =
        Stuck.destination(%{world_id: @open_world, position: @here, faction_id: @exile, crypts: [], terminals: terminals, bind: %{world_id: 1, position: {1.0, 1.0, 1.0}}})

      assert kind == :resurrection_point
      assert label == "the Holo-Crypt at Transmat 2"
      assert location.position == BindPoint.arrival(Enum.at(terminals, 1)).position
      assert location.source == :stuck

      # a Dominion player may use the Dominion terminal (faction 2) too, and it is nearer
      {:ok, _, :resurrection_point, "the Holo-Crypt at Transmat 3"} =
        Stuck.destination(%{world_id: @open_world, position: @here, faction_id: @dominion, crypts: [], terminals: terminals})
    end

    test "no terminal in the world: the bind point" do
      bind = %{world_id: @open_world, zone_id: 5, position: {7.0, 8.0, 9.0}, rotation: {0.0, 0.0, 0.0}}
      {:ok, location, :bind_point, "your bind point"} = Stuck.destination(%{world_id: @open_world, position: @here, faction_id: @exile, crypts: [], terminals: [], bind: bind})
      assert location.position == {7.0, 8.0, 9.0}
    end

    test "no terminal and no bind point: the zone's entry, the nearest start of the game in the world" do
      starts = [
        %{world_id: @open_world, zone_id: 648, position: {4110.0, -658.0, -5145.0}, rotation: {0.3, 0.0, 0.0}},
        %{world_id: @open_world, zone_id: 648, position: {120.0, 10.0, 100.0}, rotation: {0.0, 0.0, 0.0}},
        %{world_id: 1, zone_id: 1, position: {100.0, 10.0, 100.0}, rotation: {0.0, 0.0, 0.0}}
      ]

      {:ok, location, :zone_entry, "the entry of this zone"} =
        Stuck.destination(%{world_id: @open_world, position: @here, faction_id: @exile, crypts: [], terminals: [], starts: starts, bind: nil})

      assert location.position == {120.0, 10.0, 100.0}
    end

    test "nothing in the world at all: the faction's starting zone" do
      {:ok, location, :faction_start, _} =
        Stuck.destination(%{world_id: 424_242, position: @here, faction_id: @dominion, crypts: [], terminals: [], starts: [], bind: nil})

      assert location.world_id == BezgelorCore.Zone.default_spawn(@dominion).world_id
    end

    # GitHub #2961: Palaver Point (world 3519) has one way in and no start location. (The other open
    # worlds without them keep their first marker: `BezgelorWorld.Stuck.OpenWorldsTest`, on the client's tables.) The
    # fallback was the world's first WorldLocation2 (53093), 190 m away in the same place.
    test "Palaver Point: out of that world, never to a marker inside it" do
      for {faction, position} <- [
            {@exile, {715.17, 0.25, -961.47}},
            {@dominion, {687.673, 1.87, -967.103}}
          ] do
        {:ok, location, :faction_start, "the starting area of your faction"} =
          Stuck.destination(%{
            world_id: 3519,
            position: position,
            faction_id: faction,
            terminals: [],
            bind: nil
          })

        assert location.world_id == BezgelorCore.Zone.default_spawn(faction).world_id
        refute location.world_id == 3519

        # With a bind point it is that, not the Holo-Crypt inside.
        bind = %{world_id: 51, position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}}

        assert {:ok, %{world_id: 51}, :bind_point, _} =
                 Stuck.destination(%{
                   world_id: 3519,
                   position: position,
                   faction_id: faction,
                   bind: bind
                 })
      end
    end

    test "an instance: its start, before the bind point, so the group stays together" do
      doc = BezgelorData.Instances.for_world(382)
      start = BezgelorData.Instances.start(doc)

      {:ok, location, :instance_start, "the start of this place"} =
        Stuck.destination(%{world_id: 382, position: @here, faction_id: @exile, bind: %{world_id: 426, position: {1.0, 1.0, 1.0}}})

      assert location.position == start.position
      assert location.world_id == 382
    end

    test "an instance one may leave: at its start, or with no start, out of the instance" do
      # They Came from Fragment Zero! (world 3180, an expedition): its start is WorldLocation2 48725.
      start = BezgelorData.Instances.start(BezgelorData.Instances.for_world(3180)).position
      {sx, sy, sz} = start
      bind = %{world_id: 426, position: {1.0, 1.0, 1.0}}

      assert {:ok, nil, :instance_exit, "where you entered this place"} =
               Stuck.destination(%{world_id: 3180, position: {sx + 5.0, sy, sz - 5.0}, faction_id: @exile, bind: bind})

      assert {:ok, %{position: ^start}, :instance_start, _} =
               Stuck.destination(%{world_id: 3180, position: {sx + 60.0, sy, sz}, faction_id: @exile, bind: bind})

      assert {:ok, nil, :instance_exit, _} =
               Stuck.destination(%{world_id: 3180, position: @here, faction_id: @exile, bind: bind, instance: nil})

      assert Stuck.instance_exit_radius() == 15.0
    end
  end

  describe "Cooldowns" do
    test "start, time left, clear" do
      id = System.unique_integer([:positive])
      assert Cooldowns.left_ms(id) == 0
      Cooldowns.start(id, 5_000)
      assert Cooldowns.left_ms(id) in 4_000..5_000
      Cooldowns.clear(id)
      assert Cooldowns.left_ms(id) == 0
      assert Cooldowns.start(nil) == :ok
    end
  end

  describe "the chat command" do
    defmodule FakeZone do
      def stuck_start(zone, guid, req) do
        send(self(), {:stuck_start, zone, guid, req})
        Process.get(:stuck_reply, {:ok, %{wait_ms: 10_000}})
      end

      def stuck_cancel(_zone, _guid), do: Process.get(:cancel_reply, :cancelled)
    end

    @session %{in_world: true, entity_guid: 77, world_id: 426, instance_id: 1}

    defp run(text, session \\ @session), do: Chat.run(text, session, zone: FakeZone, bind: nil) |> Enum.join(" ")

    test "help says what it does, in plain words" do
      help = Chat.run("help", @session) |> Enum.join(" ")
      assert help =~ "stand still for 10 seconds"
      assert help =~ "5 minutes"
      assert help =~ "/c bug"
    end

    test "a start tells the player to hold still" do
      text = run("")
      assert text =~ "Hold still for 10 seconds"
      assert text =~ "Moving or being hit cancels it"
      assert_received {:stuck_start, {426, 1}, 77, %{bind: nil}}
    end

    test "each refusal is a short sentence" do
      for {reason, fragment} <- [
            {:dead, "while dead"},
            {:already_waiting, "already waiting"},
            {:combat, "in combat"},
            {:encounter, "anyone in this instance is fighting"},
            {:pvp, "battleground"},
            {{:cooldown, 90_000}, "again in 2 minutes"},
            {{:cooldown, 30_000}, "again in 1 minute."}
          ] do
        Process.put(:stuck_reply, {:error, reason})
        assert run("") =~ fragment
      end
    end

    test "outside the world, on a taxi or while a teleport is pending, nothing is sent to the zone" do
      assert run("", %{}) =~ "only use /c stuck in the world"
      assert run("", Map.put(@session, :taxi_flight, %{})) =~ "taxi"
      assert run("", Map.put(@session, :pending_teleport, true)) =~ "already being moved"
      refute_received {:stuck_start, _, _, _}
    end

    test "cancel" do
      assert run("cancel") == ""
      Process.put(:cancel_reply, :none)
      assert run("cancel") =~ "nothing to cancel"
    end
  end
end
