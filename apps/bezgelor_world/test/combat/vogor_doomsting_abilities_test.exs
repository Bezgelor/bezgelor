defmodule BezgelorWorld.Combat.VogorDoomstingAbilitiesTest do
  @moduledoc """
  Two group bosses that only swung their auto-attack cast the spells the client has for them
  (`creature_abilities.json`): Warlord Vogor (Creature2 22356, Galeras) two of the "Osun Male 2H Hammer
  (Base - Tank)" kit, Bludgeon (73113) and Leaping Spin Slam (73116); Doomsting (30321, Celestion)
  Doomsting's Flurry (71203), which names it. In a real zone each spell starts, warns before its first hit
  and hits a player who stays in it.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.CreatureAbilities
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{CreatureAbilityRotation, CreatureCombat, Instance}

  @vogor 22_356
  @bludgeon 73_113
  @leaping_spin_slam 73_116
  @doomsting 30_321
  @flurry 71_203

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

  defp abilities(creature_id) do
    creature_id
    |> CreatureAbilityRotation.for_creature(CreatureCombat.auto_attacks(creature_id))
    |> Enum.map(& &1.spell4_id)
    |> Enum.sort()
  end

  test "both have their spells, and none is held back for want of a warning" do
    assert abilities(@vogor) == [@bludgeon, @leaping_spin_slam]
    assert abilities(@doomsting) == [@flurry]

    for id <- [@vogor, @doomsting],
        do: assert(CreatureAbilityRotation.held_back(id, CreatureCombat.auto_attacks(id)) == [])
  end

  # A player and the boss 4 m in front of them, with `spell` the first of its abilities to come up. Returns
  # the damage rows of that cast that hit the player, in order.
  defp hits(ctx, creature_id, level, spell) do
    now = System.monotonic_time(:millisecond)
    player = enter_player(ctx.zone, 1, position: @pos, health: 1_000_000, level: level)

    boss =
      spawn_creature(ctx.world_id, ahead(@pos, 0.0, 4.0),
        creature_id: creature_id,
        health: 1_000_000,
        level: level
      )

    view(boss, zone_state(ctx.zone).player_info[player].connection)
    flush_sent()

    ready = creature_id |> abilities() |> Map.new(&{&1, now + 60_000}) |> Map.put(spell, now - 1)
    :ok = Instance.update_creature(ctx.zone, boss, &Map.put(&1, :ability_ready, ready))
    Instance.creature_enter_combat(ctx.zone, boss, player)

    # The longest of the three runs for 3.5 s.
    packets = collect(8_000, 1)

    cast =
      Enum.find_value(packets, fn {opcode, data} ->
        with :server_spell_start <- opcode,
             %{spell4_id: ^spell, caster_id: ^boss} = start <- SpellPacketDecode.start(data),
             do: start,
             else: (_ -> nil)
      end)

    assert cast, "the creature never cast #{spell}"

    for {:server_spell_go, data} <- packets,
        go = SpellPacketDecode.go(data),
        go.server_unique_id == cast.server_unique_id,
        %{unit_id: ^player, effects: effects} <- go.targets,
        %{spell4_effect_id: row, damage: damage} when not is_nil(damage) <- effects,
        do: row
  end

  test "Vogor's Bludgeon hits four times", ctx do
    assert hits(ctx, @vogor, 22, @bludgeon) == [189_295, 189_296, 189_297, 189_298]
  end

  test "Vogor's Leaping Spin Slam hits the player who stays in its circle", ctx do
    rows = hits(ctx, @vogor, 22, @leaping_spin_slam)
    assert rows != []
    assert Enum.all?(rows, &(&1 == 189_307))
  end

  test "Doomsting's Flurry hits four times", ctx do
    assert hits(ctx, @doomsting, 8, @flurry) == [182_449, 182_450, 182_451, 182_452]
  end
end
