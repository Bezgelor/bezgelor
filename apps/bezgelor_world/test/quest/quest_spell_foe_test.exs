defmodule BezgelorWorld.Quest.QuestSpellFoeTest do
  @moduledoc """
  A creature the player can fight stays when a quest spell hits it and no step of the quest wants it any more; an
  object the spell used up, a body it took a sample from and a mine it was used on go from the player's view.

  Player report 3709: with "Kill Eldan constructs" of "GOOPed!" (6975) done, the GOOP Cannon made its targets
  vanish. Its spell (69964) puts a Moment of Opportunity on a target for 3 s and takes 5% of its maximum health a
  second for 8 s.
  """
  use BezgelorDb.DataCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3, view: 2]

  import BezgelorWorld.ScriptCase,
    only: [
      start_zone: 1,
      connection: 0,
      enter: 3,
      collect_packets: 1,
      collect_packets_for: 1,
      eventually: 2
    ]

  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Handler.QuestHandler.CastObjectiveAbility
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.Instance

  @exile 167
  @dominion 166
  @position {2783.8, -986.4, -1663.6}

  test "GOOPed!: with the kills done, a construct hit by the GOOP Cannon counts and stays" do
    # The N22 Protector (32683), faction 1180.
    hit = cast(6975, [4, 5], 36_528, {32_683, 1180})
    assert eventually(fn -> objectives(hit) == [5, 5] end, 10_000)
    # The panel comes with the shot. The unit at the aimed point stays for the second its circle is drawn (#1446).
    early = until(:server_story_panel_custom_show, 10_000) ++ collect_packets_for(400)
    late = collect_packets_for(2_000)
    refute Enum.any?(early, &match?({:server_entity_destroy, _}, &1))
    assert Enum.any?(late, &match?({:server_entity_destroy, _}, &1))
    packets = early ++ late

    refute destroyed?(packets, hit)
    refute hidden?(hit)

    # The panel of a construct hit (`BezgelorWorld.Scripts.GoopCannon`).
    assert [483_186] =
             for(
               {:server_story_panel_custom_show, <<text::little-32, _::bits>>} <- packets,
               do: text
             )
  end

  test "Makin' Cubacon: the corpse of a foe the quest spell killed stays" do
    # 41260 takes all of the maximum health of the mutated Cuboar (26252, faction 409) in one hit.
    hit = cast(7962, [3], 41_260, {26_252, 409}, side: @dominion, health: 1)
    assert eventually(fn -> objectives(hit) == [4] end, 10_000)
    packets = collect_packets_for(1_000)

    assert dead?(hit)
    refute destroyed?(packets, hit)
    refute hidden?(hit)
  end

  test "Tinder: so does one the ability killed that casts the quest's spell" do
    # 39991 burns; 39992, which the step names, has no damage of its own. A Ravenous (32497, faction 740). It fires in its
    # quest's zone only (`Abilities.fires_in?/2`): Grimhold's Last Stand (1757) is a place of the step.
    hit = cast(6904, [1, 3], 39_991, {32_497, 740}, health: 1, area: 1757)
    assert eventually(fn -> objectives(hit) == [1, 4] and dead?(hit) end, 10_000)
    packets = collect_packets_for(1_000)

    refute destroyed?(packets, hit)
    refute hidden?(hit)
  end

  test "Flush the Ambush: a Suspicious Bush, which no player can hurt, is destroyed by the search itself" do
    # Its steps, in order: the searches (12521) and the kills (10299); the bush is 31054, faction 219.
    hit = cast(6625, [0, 0], 34_684, {31_054, 219})
    # (for everybody: it is not taken out of the one player's view before)
    assert eventually(fn -> dead?(hit) end, 10_000)
    assert objectives(hit) == [1, 0]
    refute hidden?(hit)
  end

  test "Timely Observations: a dead Augmented goes once its sample is taken" do
    # The body (34081, faction 233) was there before the spell, which only takes the sample (38090).
    hit = cast(7090, [4], 38_090, {34_081, 233}, side: @dominion, state: :dead)
    assert eventually(fn -> hidden?(hit) end, 10_000)
    assert objectives(hit) == [5]
  end

  test "Minefields and Mischief: a Strain Mine the Holoprojector was used on goes" do
    # 39679, faction 1187: a hazard, not a fighter.
    hit = cast(8939, [3], 47_942, {39_679, 1187}, side: @dominion)
    assert eventually(fn -> hidden?(hit) end, 10_000)
  end

  test "A Plan For Every Contingency: a Defiled Protector the spell rebooted goes" do
    # 43164 sets its faction (41884, faction 978) for good, which the zone does for players only. It takes a target
    # with at most half its health (prerequisite 17071).
    hit = cast(8604, [3], 43_164, {41_884, 978}, health: 40_000)
    assert eventually(fn -> hidden?(hit) end, 10_000)
  end

  # The player, on `quest`, casts its ability `spell` at the spot of a unit of `creature` 4.5 m ahead (outside the
  # reach of a mine, inside that of every spell here). `health:` is the unit's health, its maximum stays.
  defp cast(quest, objectives, spell, {creature, faction}, opts \\ []) do
    character = System.unique_integer([:positive])
    MemoryStore.reset(character)
    on_exit(fn -> MemoryStore.reset(character) end)

    MemoryStore.save_quest(character, %{
      id: quest,
      state: QuestLog.state(:accepted),
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    # (The zone's own binding of the cannon's spell: `Scripts.GoopCannon`.)
    scripts =
      for {module, args} <- Registry.lookup(:spell, 69_964), do: {:spell, [69_964], module, args}

    {world, 1} = zone = start_zone(scripts: scripts)
    {x, y, z} = @position
    {tx, ty, tz} = position = {x, y, z - 4.5}

    target =
      spawn_creature(world, position,
        creature_id: creature,
        faction: faction,
        level: 11,
        health: 100_000
      )

    if health = opts[:health] do
      :ok = Instance.update_creature(zone, target, &put_in(&1.entity.health, health))
    end

    if state = opts[:state] do
      :ok = Instance.update_creature(zone, target, &%{&1 | ai: %{&1.ai | state: state}})
    end

    conn = connection()
    character_row = [class: 3, level: 12, faction_id: opts[:side] || @exile, world_zone_id: opts[:area]]
    player = enter(zone, conn, id: character, position: @position, character: character_row)
    view(target, conn)
    collect_packets(100)

    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(17)
      |> PacketWriter.write_bits(spell, 18)
      |> PacketWriter.write_uint32(target)
      |> PacketWriter.write_float32(tx)
      |> PacketWriter.write_float32(ty)
      |> PacketWriter.write_float32(tz)
      |> PacketWriter.to_binary()

    session = %{world_id: world, instance_id: 1, entity_guid: player}
    assert {:ok, _} = CastObjectiveAbility.handle(payload, %{session_data: session})
    %{character: character, quest: quest, zone: zone, player: player, target: target}
  end

  defp objectives(hit), do: MemoryStore.dump(hit.character).quests[hit.quest].objectives
  defp hidden?(hit), do: MapSet.member?(Instance.hidden_units(hit.zone, hit.player), hit.target)

  defp dead?(hit) do
    hit.zone
    |> Instance.creatures_in_range(@position, 20.0, true)
    |> Enum.any?(&(&1.entity.guid == hit.target and &1.ai.state == :dead))
  end

  # The packets up to the first of opcode `op`, it included, for at most `ms`.
  defp until(op, ms, packets \\ []) do
    receive do
      {:sent, ^op, data, _} -> Enum.reverse([{op, data} | packets])
      {:sent, other, data, _} -> until(op, ms, [{other, data} | packets])
    after
      ms -> Enum.reverse(packets)
    end
  end

  defp destroyed?(packets, %{target: target}) do
    Enum.any?(packets, fn
      {:server_entity_destroy, <<^target::little-32, _::binary>>} -> true
      _ -> false
    end)
  end
end
