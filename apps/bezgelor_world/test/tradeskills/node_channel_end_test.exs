defmodule BezgelorWorld.Tradeskills.NodeChannelEndTest do
  @moduledoc """
  A gathering tool's channel on a dug-in node ends when the node breaks: the node breaks with no
  death state (`Spell.Caster`, quiet_node_break) and is gathered and removed, so the channel's next
  pulse (finding its target broken or gone) sends the cast's
  ServerSpellFinish at once, rather than the client keeping the tool's animation running to the
  channel's end (10 s for a Novice pickaxe). A player who moves during a channel
  keeps gathering only while the tool can still reach the node.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Tradeskills
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag :database

  @position {3606.116, -844.536, -2145.469}
  @iron_node 18_563
  @pickaxe 12_631
  @pickaxe_spell 42_389

  @relic_node 26_369
  @relic_blaster 22_154
  @blaster_spell 42_413
  @ridge_world 8
  @near {98.0, -100.0, 50.0}

  setup context do
    BezgelorDb.DataCase.checkout_sandbox(%{async: false})

    world_id =
      if context[:relic], do: @ridge_world, else: 990_000 + System.unique_integer([:positive])

    instance_id = System.unique_integer([:positive])

    {:ok, pid} =
      InstanceSupervisor.start_instance(world_id, instance_id, %{
        id: world_id,
        name: "NodeChannelEndTest"
      })

    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, instance_id) end)

    c = player("ChannelHand", level: 10).character
    {skill, tool} = if context[:relic], do: {18, @relic_blaster}, else: {13, @pickaxe}
    {:ok, _} = Tradeskills.learn(%{id: c.id, name: c.name}, skill, 0)

    if context[:relic] do
      {:ok, model} =
        c.id |> BezgelorWorld.Inventory.load() |> BezgelorWorld.Inventory.create(tool, 1, :admin)

      {:ok, _} = BezgelorWorld.Inventory.commit(model)
    end

    item = c.id |> BezgelorDb.Inventory.get_items(:bag) |> Enum.find(&(&1.item_id == tool))
    {:ok, _} = BezgelorDb.Inventory.move_item(item, :equipped, 0, 6)
    {:ok, zone: {world_id, instance_id}, world_id: world_id, pid: pid, character: c}
  end

  # The player (whose packets come to this test) in the zone, with a node of `health` in front of it.
  defp stand_at_node(ctx, health, creature_id \\ @iron_node, position \\ @position) do
    c = ctx.character
    guid = EntityId.player(c.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: c.name,
      level: 10,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      c
      | race: 1,
        level: 10,
        total_xp: 0,
        faction_id: 167,
        active_path: 0,
        world_id: ctx.world_id,
        world_zone_id: 0,
        title: 0
    }

    conn = self()
    :ok = Instance.enter(ctx.zone, entity, character, conn)
    on_exit(fn -> BezgelorWorld.SocialCase.logout(c, conn) end)

    {x, y, z} = position

    send(
      ctx.pid,
      {:harvest_respawn,
       %{entity_type: 5, creature_id: creature_id, position: [x, y, z], display_info: 27_356}}
    )

    [%{entity: %{guid: node}}] =
      Enum.filter(
        Instance.creatures_in_range(ctx.zone, position, 5.0),
        &(&1.entity.creature_id == creature_id)
      )

    :ok =
      Instance.update_creature(ctx.zone, node, fn n ->
        %{n | entity: %{n.entity | health: health, max_health: health}}
      end)

    {guid, node}
  end

  test "a node broken by the first pulse ends the channel at the next, not at its end", ctx do
    {guid, node} = stand_at_node(ctx, 50)
    started = System.monotonic_time(:millisecond)

    Instance.cast_spell(ctx.zone, guid, %{
      spell4_id: @pickaxe_spell,
      target_id: node,
      client_cast_id: 1,
      user_initiated: false
    })

    # The first pulse (500 ms) breaks it; the second (1.5 s) finds it broken and finishes the cast.
    assert_receive {:"$gen_cast", {:send_packet, :server_spell_finish, _}}, 4_000
    assert System.monotonic_time(:millisecond) - started < 4_000
  end

  describe "a relic blaster already channeling" do
    @describetag relic: true, tmp_dir: true

    setup %{tmp_dir: dir} do
      previous = Application.get_env(:bezgelor_data, :terrain_dir)
      Application.put_env(:bezgelor_data, :terrain_dir, dir)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
          else: Application.delete_env(:bezgelor_data, :terrain_dir)
      end)

      BezgelorWorld.FloorsFixture.write_map(dir, "smorettestworld", 64, 64, fn x, _z ->
        if x in 100..104, do: -94.0, else: -100.0
      end)

      :ok
    end

    test "losing sight of a nearby node ends the channel on the next pulse", ctx do
      across = {106.0, -100.0, 50.0}
      refute BezgelorWorld.Sight.clear?(@ridge_world, @near, across)
      check_channel_end(ctx, across)
    end

    test "leaving tool range ends the channel while the node is still in view", ctx do
      far = {68.0, -100.0, 50.0}
      assert BezgelorWorld.Sight.clear?(@ridge_world, @near, far)
      check_channel_end(ctx, far)
    end

    test "moving eight metres in clear sight keeps the channel going", ctx do
      {guid, node, hp} = start_channel(ctx)
      :ok = Instance.update_entity_position(ctx.zone, guid, {90.0, -100.0, 50.0})
      remaining = hp.()
      BezgelorWorld.TestHelpers.wait_until(fn -> hp.() < remaining end, 3_000)
      assert gathering(ctx, guid) == node
    end

    defp gathering(ctx, guid) do
      BezgelorWorld.Spell.Caster.gathering(:sys.get_state(ctx.pid).player_info[guid].caster)
    end

    defp start_channel(ctx) do
      {guid, node} = stand_at_node(ctx, 100_000, @relic_node, @near)
      hp = fn -> Instance.get_creature(ctx.zone, node).entity.health end

      Instance.cast_spell(ctx.zone, guid, %{
        spell4_id: @blaster_spell,
        target_id: node,
        client_cast_id: 1,
        user_initiated: false
      })

      BezgelorWorld.TestHelpers.wait_until(fn -> hp.() < 100_000 end, 3_000)
      assert gathering(ctx, guid) == node
      {guid, node, hp}
    end

    defp check_channel_end(ctx, destination) do
      {guid, _node, hp} = start_channel(ctx)
      :ok = Instance.update_entity_position(ctx.zone, guid, destination)
      remaining = hp.()
      assert_receive {:"$gen_cast", {:send_packet, :server_spell_finish, _}}, 3_000
      assert is_nil(gathering(ctx, guid))
      assert hp.() == remaining
    end
  end
end
