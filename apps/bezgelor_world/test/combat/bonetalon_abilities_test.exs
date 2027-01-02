defmodule BezgelorWorld.Combat.BonetalonAbilitiesTest do
  @moduledoc """
  Bonetalon (Creature2 37469, "WANTED: Bonetalon" 7631, Galeras), a Prime Ravenok of level 17, only swung his auto-attack
  (GitHub #4881): no capture has his casts, and his archived page was not among those the lists were made from. It names
  Ravenok Rush (34454), Tooth and Nail (34455), Head and Shoulders (55137) and Tail Winds (58483):
  https://web.archive.org/web/20160405064034/http://www.jabbithole.com/npcs/bonetalon-16

  He casts the last two (`creature_ability_kits.json`). In a real zone each warns first and hits a player who stays in it.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.CreatureAbilities
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{CreatureAbilityRotation, CreatureCombat, Instance}

  @bonetalon 37_469
  @rush 34_454
  @tooth_and_nail 34_455
  @head_and_shoulders 55_137
  @tail_winds 58_483

  @pos {1000.0, 10.0, 1000.0}

  setup do
    # The test's connection is no viewer of the creature, so it sees the whole zone (range 0).
    previous_view = Application.get_env(:bezgelor_world, :player_view)
    Application.put_env(:bezgelor_world, :player_view, range: 0.0)
    CreatureAbilities.reload()

    packet_log(false)
    {zone, world_id} = start_zone()

    on_exit(fn ->
      if previous_view,
        do: Application.put_env(:bezgelor_world, :player_view, previous_view),
        else: Application.delete_env(:bezgelor_world, :player_view)
    end)

    {:ok, zone: zone, world_id: world_id}
  end

  defp abilities do
    @bonetalon
    |> CreatureAbilityRotation.for_creature(CreatureCombat.auto_attacks(@bonetalon))
    |> Enum.map(& &1.spell4_id)
    |> Enum.sort()
  end

  test "his page's list is his, without the charge that kills at once" do
    assert CreatureAbilities.source(@bonetalon) == :page
    refute @rush in CreatureAbilities.spell_ids(@bonetalon)
    assert abilities() == [@head_and_shoulders, @tail_winds]
  end

  test "Tooth and Nail, which lands as its mark appears, waits for a recording" do
    assert CreatureAbilityRotation.held_back(@bonetalon, CreatureCombat.auto_attacks(@bonetalon)) ==
             [@tooth_and_nail]
  end

  # A player and the boss 3 m in front of them, with `spell` the first of his abilities to come up. Returns
  # the damage rows of that cast that hit the player, in order.
  defp hits(ctx, spell) do
    now = System.monotonic_time(:millisecond)

    player =
      enter_player(ctx.zone, 1, position: @pos, health: 1_000_000, level: 17, luck: false)

    boss =
      spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0),
        creature_id: @bonetalon,
        health: 1_000_000,
        level: 17
      )

    view(boss, zone_state(ctx.zone).player_info[player].connection)
    flush_sent()

    ready = abilities() |> Map.new(&{&1, now + 60_000}) |> Map.put(spell, now - 1)
    :ok = Instance.update_creature(ctx.zone, boss, &Map.put(&1, :ability_ready, ready))
    Instance.creature_enter_combat(ctx.zone, boss, player)

    # The longer of the two runs for 5 s.
    packets = collect(9_000, 1)

    cast =
      Enum.find_value(packets, fn {opcode, data} ->
        with :server_spell_start <- opcode,
             %{spell4_id: ^spell, caster_id: ^boss} = start <- SpellPacketDecode.start(data),
             do: start,
             else: (_ -> nil)
      end)

    assert cast, "Bonetalon never cast #{spell}"

    for {:server_spell_go, data} <- packets,
        go = SpellPacketDecode.go(data),
        go.server_unique_id == cast.server_unique_id,
        %{unit_id: ^player, effects: effects} <- go.targets,
        %{spell4_effect_id: row, damage: damage} when not is_nil(damage) <- effects,
        do: row
  end

  test "Head and Shoulders hits the player who stays in front of him", ctx do
    rows = hits(ctx, @head_and_shoulders)
    assert rows != []
    assert Enum.all?(rows, &(&1 in 131_602..131_605))
  end

  test "Tail Winds hits the player who stays in it", ctx do
    rows = hits(ctx, @tail_winds)
    assert rows != []
    assert Enum.all?(rows, &(&1 == 140_046))
  end
end
