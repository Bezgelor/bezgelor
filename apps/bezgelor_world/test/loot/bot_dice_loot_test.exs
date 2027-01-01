defmodule BezgelorWorld.Loot.BotDiceLootTest do
  @moduledoc """
  What a kill leaves in a real zone for a bot with a seed and no group comes from the bot's own dice
  (`BezgelorWorld.BotDice`): the same seed, the same drops.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.{BotDice, CreatureManager}
  alias BezgelorWorld.Loot.Settings
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag :database

  # Famished Boreal Snowstalker, as in zone_loot_test.exs.
  @snowstalker 11_441
  @position {4125.596, -686.9635, -5246.481}

  setup do
    BezgelorDb.DataCase.checkout_sandbox(%{async: false})
    Settings.reset()
    world_id = 960_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "BotLoot"})

    on_exit(fn ->
      Settings.reset()
      InstanceSupervisor.stop_instance(world_id, 1)
    end)

    {:ok, world_id: world_id, pid: pid}
  end

  # A player's connection that reads nothing.
  defp connection do
    spawn_link(fn ->
      loop = fn loop ->
        receive do
          _ -> loop.(loop)
        end
      end

      loop.(loop)
    end)
  end

  defp spawn_creature(world_id) do
    {:ok, guid} = CreatureManager.spawn_creature(1, @position, world_id)

    :ok =
      Instance.update_creature({world_id, 1}, guid, fn c ->
        entity =
          %{
            c.entity
            | creature_id: @snowstalker,
              health: 30,
              max_health: 30,
              level: 10,
              faction: 1208
          }
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: 1208, faction2: 1208, entity_type: 0})
      end)

    guid
  end

  # What ten kills leave for a character that rolls from `seed`, in the order of the kills.
  defp loot(ctx, seed) do
    c = player("Seeded", level: 10).character
    guid = EntityId.player(c.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: c.name,
      level: 10,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      id: c.id,
      name: c.name,
      class: c.class,
      race: 1,
      level: 10,
      total_xp: 0,
      faction_id: 167,
      active_path: 0,
      world_id: ctx.world_id,
      world_zone_id: 0,
      title: 0
    }

    :ok = Instance.enter({ctx.world_id, 1}, entity, character, connection())
    on_exit(fn -> BotDice.stop(c.id) end)
    BotDice.start(c.id, seed)

    for _ <- 1..10 do
      creature = spawn_creature(ctx.world_id)
      {:ok, :killed, _} = CreatureManager.damage_creature(ctx.world_id, creature, guid, 100)

      left =
        for %{owner: ^creature, drop: drop} <- Instance.loot_list(ctx.pid).drops,
            do: {drop.kind, drop.item_id, drop.count}

      Enum.sort(left)
    end
  end

  test "the same seed, the same drops; another seed, others", ctx do
    first = loot(ctx, 42)
    assert List.flatten(first) != []
    assert loot(ctx, 42) == first
    assert loot(ctx, 43) != first
  end
end
