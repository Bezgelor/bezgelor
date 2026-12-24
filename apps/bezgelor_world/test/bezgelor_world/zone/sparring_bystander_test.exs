defmodule BezgelorWorld.Zone.SparringBystanderTest do
  @moduledoc """
  What the staged fights (`Zone.Sparring`, off by default, GitHub #1364, player report 195) do to the players round them,
  in the Northern Wilds: the yetis attack the Crash Survivors, who cower as the captures show them; nobody loses health
  or dies; who only watches gets no experience, loot or quest credit; who stands more than 40 m away is sent nothing;
  a player who comes near a yeti or hits it has its fight, as without the staged ones.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.AI
  alias BezgelorWorld.{CreatureViewers, Test.SpellPacketDecode}
  alias BezgelorWorld.Zone.{Creatures, Sparring}

  @moduletag timeout: 300_000

  @world 426
  @yeti 51_126
  @survivors [11_172, 11_173]
  @health 10_000

  # What a player who did something is sent.
  @earnings [
    :server_experience_gained,
    :server_loot_notify,
    :server_item_add,
    :server_quest_objective_update
  ]

  setup context do
    Application.put_env(:bezgelor_world, :sparring, Map.get(context, :sparring, true))
    on_exit(fn -> Application.put_env(:bezgelor_world, :sparring, false) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 995_000 + System.unique_integer([:positive]),
        load_timeout: 60_000
      )

    {:ok, zone: zone}
  end

  defp units({world, instance}),
    do: :sys.get_state(Instance.via_tuple(world, instance), 30_000).zone_creatures

  defp unit(zone, guid), do: Map.fetch!(units(zone).creatures, guid)

  # The yetis with the survivors they were placed against.
  defp pairs(zone) do
    all = units(zone)

    for c <- Creatures.list(all),
        c.entity.creature_id == @yeti,
        partner = Map.get(c, :spar_partner),
        do: {c, Map.fetch!(all.creatures, partner)}
  end

  # A player `up` m straight above `unit`: out of everybody's reach, for a creature notices a player 15 m away at most.
  defp enter_above(zone, conn, unit, up, id) do
    {x, y, z} = unit.entity.position

    enter(zone, conn,
      id: id,
      position: {x, y + up, z},
      health: @health,
      character: [faction_id: 166]
    )
  end

  defp see(conn, units), do: for(c <- units, do: CreatureViewers.add(c.entity.guid, conn))

  # The casts of `units` among the packets, as `{caster, target}`.
  defp starts(packets, units) do
    ids = for c <- units, do: c.entity.guid

    for {:server_spell_start, data} <- packets,
        %{caster_id: caster, primary_target_id: target} = SpellPacketDecode.start(data),
        caster in ids,
        do: {caster, target}
  end

  defp health(zone, player), do: Instance.get_entity(zone, player) |> elem(1) |> Map.get(:health)

  defp bar(zone, player) do
    {:ok, entity} = Instance.get_entity(zone, player)
    {entity.health, entity.max_health}
  end

  # A player's bar is the zone's own (zone/instance.ex:3210-3217): full health from the character's
  # properties, which supersedes the health `enter/3` was given. That is the bar a fight must leave
  # untouched, and what a hit must take health from.
  defp full_bar(zone, player) do
    {health, max_health} = bar = bar(zone, player)
    assert health > 0, "#{inspect(player)} entered with #{health} health"
    assert health == max_health, "#{inspect(player)} entered at #{health}/#{max_health}"
    bar
  end

  @tag sparring: false
  test "off, as it is by default, nobody is staged", %{zone: zone} do
    refute Enum.any?(Creatures.list(units(zone)), &Map.has_key?(&1, :spar_partner))
  end

  test "the yetis attack, the survivors cower, and who watches gains and loses nothing", ctx do
    %{zone: zone} = ctx
    pairs = pairs(zone)
    assert length(pairs) >= 20
    {yeti, survivor} = hd(pairs)
    assert survivor.entity.creature_id in @survivors
    assert Sparring.cowers?(survivor.entity.creature_id)
    refute Sparring.cowers?(@yeti)

    conn = connection()
    see(conn, [yeti, survivor])
    watcher = enter_above(zone, conn, yeti, 30.0, 9_301)
    watcher_bar = full_bar(zone, watcher)

    # (what the entry itself sends)
    _ = collect_packets_for(1_000)
    packets = collect_packets_for(16_000)
    starts = starts(packets, [yeti, survivor])

    # A swing every 3 to 5 s, each the yeti's at the survivor.
    assert length(starts) in 2..6
    assert Enum.uniq(starts) == [{yeti.entity.guid, survivor.entity.guid}]

    for {opcode, _data} <- packets,
        do: refute(opcode in @earnings, "a bystander was sent #{opcode}")

    assert bar(zone, watcher) == watcher_bar

    # None of the pairs dies out: all at full health, nobody in a fight.
    for {y, s} <- pairs, c <- [unit(zone, y.entity.guid), unit(zone, s.entity.guid)] do
      assert c.entity.health == c.entity.max_health
      assert c.ai.state == :idle
      refute AI.dead?(c.ai)
    end

    assert script_errors(zone) == []
  end

  test "a player more than 40 m away is sent none of it", %{zone: zone} do
    {yeti, survivor} = hd(pairs(zone))
    near = connection()
    see(near, [yeti, survivor])
    enter_above(zone, near, yeti, 30.0, 9_302)

    test = self()

    # (its packets under another name, to tell the two apart)
    far =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:far, {opcode, data}})
            _ -> :ok
          end

          loop.(loop)
        end

        loop.(loop)
      end)

    see(far, [yeti, survivor])
    enter_above(zone, far, yeti, 45.0, 9_303)

    assert starts(collect_packets_for(10_000), [yeti, survivor]) != []
    assert starts(far_packets(), [yeti, survivor]) == []
  end

  defp far_packets do
    receive do
      {:far, packet} -> [packet | far_packets()]
    after
      0 -> []
    end
  end

  test "a yeti still turns on a player who comes near, and its survivor is left out of it", ctx do
    %{zone: zone} = ctx
    {yeti, survivor} = hd(pairs(zone))
    {yeti_id, survivor_id} = {yeti.entity.guid, survivor.entity.guid}
    conn = connection()
    see(conn, [yeti, survivor])

    player = enter_above(zone, conn, yeti, 30.0, 9_304)
    {player_health, _player_max} = full_bar(zone, player)

    assert eventually(fn -> Map.get(unit(zone, yeti_id), :spar_stance, false) end, 10_000),
           "the yeti never swung"

    # The bar it starts from, before the yeti notices it.
    assert bar(zone, player) == {player_health, player_health}

    {x, y, z} = yeti.entity.position
    Instance.player_moved(zone, player, {x + 2.0, y, z}, {0.0, 0.0, 0.0})

    assert eventually(fn -> unit(zone, yeti_id).ai.state == :combat end, 10_000),
           "the yeti ignores the player"

    assert eventually(fn -> health(zone, player) < player_health end, 20_000),
           "it never hit the player"

    assert health(zone, player) > 0

    # The fight is the player's: the survivor neither joins it nor is hurt.
    assert Map.keys(unit(zone, yeti_id).ai.threat_table) == [player]
    damage(zone, yeti_id, player, 1_000_000)
    assert eventually(fn -> AI.dead?(unit(zone, yeti_id).ai) end, 5_000)

    left = unit(zone, survivor_id)
    assert left.ai.state == :idle
    assert left.entity.health == left.entity.max_health
    assert script_errors(zone) == []
  end
end
