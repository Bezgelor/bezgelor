defmodule BezgelorWorld.Zone.FlyerMeleeTest do
  @moduledoc """
  A flying creature that fights with a melee attack comes down to its target (player report 62,
  bez-qycr: "I'm being attacked by a Mossbeak Shredder but it's really high in the air").

  The Mossbeak Ragewing (Creature2 30330, "Mossbeak Shredder" in the client) is a flyer by its
  Creature2 flags, its spawns in Woodhaven hover 0 to 62 m above the terrain (53 of them, a
  median of 25 m), and its attack, Gribbon Auto-Attack #1 (Spell4 6146), has a range of 5 m.
  It used to stop on the straight 3-D line to the player at reach minus a margin, which from
  above is straight above the player, and swing from there. It now stops beside the player at
  the player's height, and no swing is made from more than 3 m above or below the target.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{AI, Entity, EntityId}
  alias BezgelorWorld.{CreatureManager, CreatureViewers}
  alias BezgelorWorld.Zone.{CorpseFall, Instance, InstanceSupervisor}

  @mossbeak 30_330
  @player EntityId.player(92)
  @player_pos {1000.0, 10.0, 1000.0}

  setup do
    world_id = 941_000 + System.unique_integer([:positive])
    {:ok, _zone_pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  # A Mossbeak at `position`, hostile to the player's faction (171 vs 166), standing where it is.
  defp mossbeak(world_id, position, flags \\ %{}) do
    {:ok, guid} = CreatureManager.spawn_creature(1, position, world_id)

    :ok =
      Instance.update_creature({world_id, 1}, guid, fn c ->
        %{
          c
          | entity: %{c.entity | creature_id: @mossbeak, level: 3},
            ai: AI.new(position, wander_enabled: false)
        }
        |> Map.put(:spawn_def, %{faction1: 171, faction2: 171, entity_type: 0})
        |> then(&if(flags == %{}, do: &1, else: Map.put(&1, :script_flags, flags)))
      end)

    guid
  end

  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
          {tag, guid} when tag in [:forget_creature, :remember_creature] -> send(test, {tag, guid})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, conn) do
    player = %Entity{
      guid: @player,
      type: :player,
      name: "Bait",
      level: 3,
      position: @player_pos,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{id: 92, name: "Bait", race: 1, sex: 0, class: 1, level: 3, faction_id: 166}
    :ok = Instance.enter(zone, player, character, conn)
  end

  defp health(zone) do
    {:ok, %Entity{health: health}} = Instance.get_entity(zone, @player)
    health
  end

  defp eventually(fun, timeout \\ 4_000) do
    cond do
      fun.() -> true
      timeout <= 0 -> false
      true -> Process.sleep(50) && eventually(fun, timeout - 50)
    end
  end

  test "the Mossbeak is a flyer with a melee attack, by the client's data" do
    assert CorpseFall.flyer?(@mossbeak)
    {:ok, spell} = BezgelorData.Store.get(:spells, 6146)
    assert spell.max_range == 5.0
  end

  test "from 12 m up it comes down beside the player, not to a point straight above", %{zone: zone, world_id: w} do
    conn = connection()
    guid = mossbeak(w, {1000.0, 22.0, 1004.0})
    CreatureViewers.add(guid, conn)
    enter(zone, conn)

    assert eventually(fn ->
             match?(%{to: _}, Map.get(CreatureManager.get_creature(guid), :move))
           end)

    %{to: {tx, ty, tz}} = Map.get(CreatureManager.get_creature(guid), :move)
    {px, py, pz} = @player_pos

    # At the player's height (before: about 16, 6 m up the line), within reach beside it.
    assert_in_delta ty, py, 0.5
    horizontal = :math.sqrt((tx - px) * (tx - px) + (tz - pz) * (tz - pz))
    assert horizontal > 1.0 and horizontal < 10.0, "horizontal #{horizontal} to #{inspect({tx, ty, tz})}"

    # And it hits the player once it is there.
    assert eventually(fn -> health(zone) < 600 end, 8_000)
    CreatureViewers.remove(guid, conn)
  end

  # Its leash (40 m) was measured in three dimensions from where it flew, so one that flew higher turned back on its way
  # down, before it had reached the player (Shadowfall, GitHub #1222).
  test "from 52 m up it comes all the way down and hits the player", %{zone: zone, world_id: w} do
    conn = connection()
    guid = mossbeak(w, {1000.0, 62.0, 1004.0})
    CreatureViewers.add(guid, conn)
    enter(zone, conn)
    # (out of its own notice: an Artillerybot that flew up to it began the fight of the report)
    Instance.creature_enter_combat(zone, guid, @player)

    assert eventually(fn -> health(zone) < 600 end, 25_000), "it never reached the player"
    assert CreatureManager.get_creature(guid).ai.state == :combat
    CreatureViewers.remove(guid, conn)
  end

  test "over the ground its leash holds as any creature's", %{zone: zone, world_id: w} do
    conn = connection()
    guid = mossbeak(w, {1000.0, 22.0, 1004.0})
    CreatureViewers.add(guid, conn)
    enter(zone, conn)
    assert eventually(fn -> CreatureManager.get_creature(guid).ai.state == :combat end)

    # Its fight began 46 m from here.
    far = &Map.put(&1, :leash_position, {1000.0, 22.0, 1050.0})
    :ok = Instance.update_creature(zone, guid, far)
    assert eventually(fn -> CreatureManager.get_creature(guid).ai.state == :evade end, 2_000)
    CreatureViewers.remove(guid, conn)
  end

  test "a flyer that cannot come down does not swing from above", %{zone: zone, world_id: w} do
    conn = connection()
    # 4 m straight above the player: inside the 3-D reach (5 m + hit radii) but not level.
    guid = mossbeak(w, {1000.0, 14.0, 1000.0}, %{stationary: true})
    CreatureViewers.add(guid, conn)
    enter(zone, conn)

    # It aggroes (inside 15 m), and in 6 s (two swing intervals) has made no swing.
    assert eventually(fn -> Map.get(CreatureManager.get_creature(guid), :announced_target) == @player end)
    Process.sleep(6_000)
    assert health(zone) == 600
    CreatureViewers.remove(guid, conn)
  end

  test "the same flyer level with the player does swing", %{zone: zone, world_id: w} do
    conn = connection()
    guid = mossbeak(w, {1000.0, 11.0, 1003.0}, %{stationary: true})
    CreatureViewers.add(guid, conn)
    enter(zone, conn)

    assert eventually(fn -> health(zone) < 600 end, 8_000)
    CreatureViewers.remove(guid, conn)
  end
end
