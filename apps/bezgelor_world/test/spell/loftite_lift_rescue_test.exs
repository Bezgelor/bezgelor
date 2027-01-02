defmodule BezgelorWorld.Spell.LoftiteLiftRescueTest do
  @moduledoc """
  Slimy Feast's Loftite Lift (Ultimate Protogames): 71222 hangs a player up for 15 s and hurts it each second. After 2 s
  a circle lies at it ("Knock Clear Aura", 79400); another player who steps in is cast Knock Clear (72451), and that takes
  the lift off those within 2 m. The circle was drawn, and only who stood in it as it was laid was looked at.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 180_000

  @lift 71_222
  @circle 79_400
  @knock_clear 72_451
  @slimy 61_468
  @health 100_000_000
  @a {3.0, 0.0, 0.0}

  defmodule Lifter do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_signal(:spawn, {creature_id, position}, _ctx),
      do: [{:spawn, creature_id, position, tag: :boss, level: 50, faction: 691}]

    def on_signal(:cast, {boss, spell, player}, _ctx), do: [{:cast, boss, spell, player}]
    def on_signal(_name, _data, _ctx), do: :ok
  end

  setup do
    zone = start_zone(scripts: [{:map, :all, Lifter, nil}])
    lifted = join(zone, 7_801, @a)
    friend = join(zone, 7_802, {25.0, 0.0, 0.0})
    Instance.scripts(zone, {:signal_maps, :spawn, {@slimy, {0.0, 0.0, 0.0}}})

    boss =
      eventually(
        fn ->
          case creatures_of(zone, @slimy, {0.0, 0.0, 0.0}, 5.0) do
            [c | _] -> c.entity.guid
            _ -> nil
          end
        end,
        5_000
      )

    Instance.scripts(zone, {:signal_maps, :cast, {boss, @lift, lifted}})
    assert eventually(fn -> under?(zone, lifted, @circle) end, 6_000), "no circle at the player"
    assert under?(zone, lifted, @lift)
    {:ok, zone: zone, lifted: lifted, friend: friend}
  end

  test "a player who steps in frees the one in the lift at once", %{
    zone: zone,
    lifted: lifted,
    friend: friend
  } do
    # (nobody near: the lift holds)
    refute eventually(fn -> not under?(zone, lifted, @lift) end, 2_000)

    Instance.player_moved(zone, friend, {4.0, 0.0, 0.5}, nil)
    assert eventually(fn -> not under?(zone, lifted, @lift) end, 1_500), "nobody was freed"
    assert eventually(fn -> not under?(zone, lifted, @circle) end, 1_500), "the circle stayed"

    # The client lets go of the state: told without the word "removed" (held_state_comes_off_test.exs).
    packets = shown()
    assert knock_clears(packets) == 1

    assert [0] ==
             Enum.uniq(
               for {:server_entity_cc_state_remove, <<^lifted::little-32, _::binary>> = data} <-
                     packets,
                   do: last_bit(data)
             )

    # Free is free: the circle takes nobody any more.
    Instance.player_moved(zone, friend, {25.0, 0.0, 0.0}, nil)
    Process.sleep(600)
    Instance.player_moved(zone, friend, {4.0, 0.0, 0.5}, nil)
    Process.sleep(1_500)
    assert knock_clears() == 0
    assert script_errors(zone) == []
  end

  test "a player outside the circle frees nobody", %{zone: zone, lifted: lifted, friend: friend} do
    Instance.player_moved(zone, friend, {8.0, 0.0, 0.0}, nil)
    refute eventually(fn -> not under?(zone, lifted, @lift) end, 2_500)
    assert knock_clears() == 0
  end

  test "a lift that runs out ends the circle's work: nobody is cast Knock Clear", %{
    zone: zone,
    lifted: lifted
  } do
    assert eventually(fn -> not under?(zone, lifted, @lift) end, 16_000)
    # (the circle was laid 2 s after the lift and lasts as long)
    Process.sleep(2_500)
    assert knock_clears() == 0
    assert script_errors(zone) == []
  end

  test "a lift whose time is over counts as gone, before the tick that takes it off", %{
    zone: {world, instance} = zone,
    lifted: lifted
  } do
    [boss | _] = creatures_of(zone, @slimy, {0.0, 0.0, 0.0}, 5.0)
    state = :sys.get_state(Instance.via_tuple(world, instance))

    casts = fn state ->
      Instance.spell_world(state).aura_casts.(lifted, @lift, boss.entity.guid)
    end

    assert casts.(state) != []

    over =
      update_in(state.player_info[lifted].auras, fn auras ->
        Map.new(auras, fn {id, aura} -> {id, %{aura | expires_at: 1 - 2 ** 62}} end)
      end)

    assert casts.(over) == []
  end

  test "one who is in a lift too frees nobody", %{zone: zone, lifted: lifted, friend: friend} do
    [boss | _] = creatures_of(zone, @slimy, {0.0, 0.0, 0.0}, 5.0)
    Instance.scripts(zone, {:signal_maps, :cast, {boss.entity.guid, @lift, friend}})
    assert eventually(fn -> under?(zone, friend, @lift) end, 3_000)
    Instance.player_moved(zone, friend, {4.0, 0.0, 0.5}, nil)
    refute eventually(fn -> not under?(zone, lifted, @lift) end, 2_500)
    assert under?(zone, friend, @lift)
  end

  # -- helpers ----------------------------------------------------------------------

  defp join(zone, id, position) do
    guid = enter(zone, connection(), id: id, position: position, character: [level: 50])
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: @health, max_health: @health})
    guid
  end

  defp under?(zone, guid, spell),
    do: Enum.any?(Instance.spell_state(zone, guid)[:auras] || [], &(&1.spell4_id == spell))

  # How many times Knock Clear was cast since the last look: one player's packets show each start to both connections.
  # (The zone's state is seen before its last packets are.)
  defp knock_clears(packets \\ nil) do
    for(
      {:server_spell_start, data} <- packets || shown(),
      do: BezgelorWorld.Test.SpellPacketDecode.start(data)
    )
    |> Enum.filter(&(&1.spell4_id == @knock_clear))
    |> Enum.uniq_by(& &1.server_unique_id)
    |> length()
  end

  defp shown do
    Process.sleep(300)
    sent([])
  end

  # ServerEntityCCStateRemove: unit 32, state 5, cast 32, effect 32, then the bit.
  defp last_bit(data),
    do: Bitwise.band(Bitwise.bsr(:binary.decode_unsigned(data, :little), 101), 1)

  defp sent(acc) do
    receive do
      {:sent, op, data, _verdict} -> sent([{op, data} | acc])
    after
      0 -> acc
    end
  end
end
