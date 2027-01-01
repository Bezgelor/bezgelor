defmodule BezgelorWorld.Combat.ContractInterruptsTest do
  @moduledoc """
  "Interrupt 30 telegraphs", the contract Time Out (9936): in a real zone a player's crowd control stops a creature's
  cast, and the step moves by one. The step is of type 44 and its `data` is CombatReward 18, the interrupt's.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @contract 9936
  @player 4361
  @kick 38_017
  # [Brawler] Yeti - Melee Charged Attack: a 3 s cast.
  @charged_attack 3943
  @pos {1000.0, 10.0, 1000.0}

  setup do
    MemoryStore.reset(@player)
    on_exit(fn -> MemoryStore.reset(@player) end)

    MemoryStore.save_quest(@player, %{
      id: @contract,
      state: 1,
      flags: 2,
      objectives: [0],
      reset: nil
    })

    {zone, world_id} = start_zone()
    player = enter_player(zone, @player, position: @pos, yaw: 0.0, health: 1_000_000)
    creature = spawn_creature(world_id, ahead(@pos, 0.0, 3.0), health: 100_000)
    view(creature, zone_state(zone).player_info[player].connection)
    {:ok, zone: zone, player: player, creature: creature}
  end

  defp progress(ctx),
    do: hd(zone_state(ctx.zone).player_info[ctx.player].quests.quests[@contract].objectives)

  defp charged_attack?(data) do
    {:ok, _cast, r} = data |> PacketReader.new() |> PacketReader.read_uint32()
    match?({:ok, @charged_attack, _}, PacketReader.read_bits(r, 18))
  end

  test "stopping a creature's cast counts once", ctx do
    :ok =
      Instance.update_creature(
        ctx.zone,
        ctx.creature,
        &Map.put(&1, :attack_override, @charged_attack)
      )

    Instance.creature_enter_combat(ctx.zone, ctx.creature, ctx.player)

    eventually(
      fn ->
        Enum.any?(collect(200, @player), fn
          {:server_spell_start, data} -> charged_attack?(data)
          _ -> false
        end)
      end,
      8_000,
      "the creature never started its cast"
    )

    assert progress(ctx) == 0
    cast(ctx.zone, ctx.player, @kick, ctx.creature)
    eventually(fn -> progress(ctx) == 1 end, 3_000, "the interrupt did not count")
  end

  test "the same kick on a creature that casts nothing does not count", ctx do
    :ok = Instance.update_creature(ctx.zone, ctx.creature, &Map.put(&1, :auto_attack, false))
    cast(ctx.zone, ctx.player, @kick, ctx.creature)
    Process.sleep(1_500)
    assert progress(ctx) == 0
  end
end
