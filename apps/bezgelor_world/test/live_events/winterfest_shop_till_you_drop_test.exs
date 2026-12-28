defmodule BezgelorWorld.LiveEvents.WinterfestShopTillYouDropTest do
  @moduledoc """
  The Shop Till You Drop station of Protostar Winterfest's SuperMall (public event 679): "Gather as many
  heavy to light gifts as you can carry and put them in the drop-off chest when you can't carry anymore"
  (4601, 80 gifts banked), with "Shop till you drop as fast as you can" (4602, 250 s, beside it and done
  with it). The station opens with its gather objective (4603, "in front of the Shop 'Til You Drop
  store", marker creature 68604).

  The station's objects: the gather marker 68604, the speed-boost units 68923, the drop-off chest 68855
  and the three gifts the client's rows name (68832 Tiny Trinket, 68833 Natural Novelty, 68834 Heavy
  Hardware). They stand in the mall's instance; its objective lines are in the 679 definition's maps, as
  the Deals station's are (4476 with 4543).

  The weight rule and the chest are `BezgelorWorld.Scripts.Winterfest.ShopTillYouDrop`'s, designed
  (docs/design/designed-values.md, "The Shop Till You Drop station"): each gift has a weight (1, 2 or 3,
  the retail meter's steps), the meter holds 25 units, a heavy load slows the shopper (the client's own
  slow spells), and the drop-off chest banks what is carried by weight and takes the load off.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Scripts.Winterfest.ShopTillYouDrop, as: Station

  @event 679
  @gather 4603
  @count 4601
  @timer 4602

  @instance Path.expand(
              "../../../bezgelor_data/priv/data/instances/protostar-supermall.json",
              __DIR__
            )

  @light 68_832
  @normal 68_833
  @heavy 68_834
  @chest 68_855

  @player %{guid: 0x2000_0001, character_id: 1, name: "Shopper", class: 1, path: 0, level: 20}

  defp placed do
    @instance
    |> File.read!()
    |> Jason.decode!()
    |> Map.fetch!("spawns")
    |> MapSet.new(& &1["creature_id"])
  end

  for {label, id} <- [gather_marker: 68_604, speed_boost: 68_923, drop_off_chest: 68_855] do
    test "Shop Till You Drop: the #{label} (creature #{id}) is placed in the SuperMall's instance" do
      assert MapSet.member?(placed(), unquote(id)),
             "creature #{unquote(id)} (#{unquote(label)} of the Shop Till You Drop station) is placed nowhere " <>
               "in protostar-supermall.json; the station cannot be played without it"
    end
  end

  for {label, id} <- [light_gift: @light, normal_gift: @normal, heavy_gift: @heavy] do
    test "Shop Till You Drop: a #{label} (creature #{id}) is placed in the SuperMall's instance" do
      assert MapSet.member?(placed(), unquote(id)),
             "creature #{unquote(id)} (a #{unquote(label)} of the Shop Till You Drop station) is placed " <>
               "nowhere in protostar-supermall.json; the station cannot be played without it"
    end
  end

  test "the station's script is registered with the engine for event 679" do
    scripts = BezgelorWorld.Script.Registry.lookup(:public_event, @event)

    assert Enum.any?(scripts, fn {module, _args} -> module == Station end),
           "the station's script is not registered for public event #{@event}: #{inspect(scripts)}"
  end

  test "the data gives the station its timer beside its count" do
    d = Definitions.get(@event)

    assert @timer in Map.get(d.alongside, @count, [])
    assert @timer in Map.get(d.succeed_with, @count, [])
    assert @timer in d.may_fail
    assert @timer in d.not_required
  end

  test "the clock is the bonus: the station has no time goal of its own (the run's pay does not wait on it)" do
    d = Definitions.get(@event)

    assert BezgelorWorld.PublicEvent.Run.time_goal(d, @gather) == nil
  end

  # The definition as the server reads it, with the step order the run plays (the order is the 679
  # definition's, driven by the run's own file).
  defp definition do
    Definitions.get(@event)
    |> Map.put(:sequence, [[@gather], [@count]])
    |> Map.put(:start, %{kind: :script})
  end

  defp started do
    {e, _out} = PublicEvent.new(Data.template(@event), definition(), 0)
    {e, _} = PublicEvent.join(e, @player, 0)
    e
  end

  # The group stands in front of the Shop 'Til You Drop store: the gather objective succeeds and the
  # station opens.
  defp at_the_station do
    {e, _out} = PublicEvent.tick(started(), 1_000, %{@gather => 1})
    e
  end

  defp bank(e, n) do
    Enum.reduce(1..n, {e, []}, fn _, {e, out} ->
      {e, more} = PublicEvent.advance(e, @count, 1, 2_000, @player.guid)
      {e, out ++ more}
    end)
  end

  test "the gather opens the station: the count beside the 250 s goal (four minutes ten seconds)" do
    e = at_the_station()

    assert e.objectives[@gather].status == :succeeded
    assert e.objectives[@count].status == :active
    assert PublicEvent.required(e.objectives[@count]) == 80
    # The timer opens with it and is not one of the steps the run waits for.
    assert e.objectives[@timer].status == :active
    assert e.objectives[@timer].def.failure_ms == 250_000
    assert e.status == :active
  end

  test "eighty gifts banked are the station, in time" do
    e = at_the_station()

    {e, _} = bank(e, 79)
    assert e.objectives[@count].count == 79
    assert e.objectives[@count].status == :active

    {e, out} = bank(e, 1)
    assert e.objectives[@count].status == :succeeded
    assert e.objectives[@count].count == 80
    # In time: the 250 s goal succeeds with it rather than running out.
    assert e.objectives[@timer].status == :succeeded
    assert Enum.any?(transitions(out), &match?({:objective, @timer, :succeeded, _}, &1))
    assert PublicEvent.contribution(e, @player.character_id) > 0
  end

  test "out of time: the 250 s goal fails and the count stays open for the run to end" do
    e = at_the_station()
    activated_at = e.objectives[@timer].activated_at
    assert is_integer(activated_at)

    {e, out} = PublicEvent.tick(e, activated_at + 250_001, %{@gather => 1})
    assert e.objectives[@timer].status == :failed
    assert Enum.any?(transitions(out), &match?({:objective, @timer, :failed, _}, &1))
    # A goal that may fail does not fail the event by itself: the station's script ends it.
    assert e.status == :active
    assert e.objectives[@count].status == :active
  end

  test "the station's gift activations do not count: the chest banks them" do
    e = at_the_station()
    # An activation of a gift or of the chest is not what the count takes.
    assert PublicEvent.crediting(e, {:activate, @light, []}) == []
    assert PublicEvent.crediting(e, {:activate, @chest, []}) == []
    assert e.objectives[@count].count == 0
  end

  test "the weight rule: gifts weigh 1, 2 and 3 (the meter's steps), and the meter holds 25 units" do
    # The client's three gifts: Tiny Trinket (light), Natural Novelty (normal), Heavy Hardware (heavy).
    assert Station.weight(@light) == 1
    assert Station.weight(@normal) == 2
    assert Station.weight(@heavy) == 3
    assert Station.weight(1_234) == 1

    # A shopper starts with room for light gifts only, and each gift picked up makes room for more.
    assert Station.capacity() == 25
    assert Station.load(List.duplicate(@heavy, 8)) == 24
  end

  test "the weight rule: a load over the limit cannot be picked up, and a heavy load slows" do
    # A heavy Hardware fills a shopper's first hands, and the second one has no room: the chest is
    # the way to make room.
    assert {:carried, [@heavy]} = Station.carry([], @heavy)
    assert {:carried, [@heavy, @heavy]} = Station.carry([@heavy], @heavy)

    # Six heavy (18), two normal (4) and three light (3) fill the meter; the next light gift is refused.
    full =
      Enum.reduce(
        List.duplicate(@heavy, 6) ++ [@normal, @normal, @light, @light, @light],
        [],
        fn gift, carried ->
          {:carried, now} = Station.carry(carried, gift)
          now
        end
      )

    assert Station.load(full) == 25
    assert Station.carry(full, @light) == {:full, full}
    # A light gift still fits beside it.
    assert {:carried, [@heavy, @light]} = Station.carry([@heavy], @light)
    # Room for a light gift: it is taken.
    assert {:carried, [@light]} = Station.carry([], @light)
    # Empty hands are not slowed; a load is.
    assert Station.slow_spell([]) == nil
    assert Station.slow_spell([@light]) == Station.slow_light()
    assert Station.slow_spell([@light, @normal]) == Station.slow_normal()
    assert Station.slow_spell([@light, @heavy]) == Station.slow_heavy()
  end

  test "the client's own spells are the station's presentation" do
    # What a gift plays when it is picked up: its own activate spell (the gift rows' spell 1).
    assert Station.pickup_spell(@light) == 77_915
    assert Station.pickup_spell(@normal) == 77_917
    assert Station.pickup_spell(@heavy) == 77_918
    assert Station.pickup_spell(@chest) == nil

    # The chest, the speed boost and the load's slow are the client's own spells.
    assert Station.bank_spell() == 80_171
    assert Station.speed_aura() == 80_273
    assert Station.speed_pad() == 68_923
    assert BezgelorWorld.Zone.SpeedPads.record(68_923)[:spell4_id] == 78_054
    assert Station.chest() == 68_855
    assert Station.slow_light() == 77_924
    assert Station.slow_normal() == 77_926
    assert Station.slow_heavy() == 77_927
  end

  test "the drop-off chest banks what is carried and leaves nothing behind" do
    carried = Enum.map(1..5, fn _ -> @light end) ++ [@heavy]

    # By weight: five light (1 each) and a heavy (3) are eight of the eighty.
    assert Station.banked(carried) == 8
    assert Station.after_banking(carried) == []
    # An empty pair of hands banks nothing.
    assert Station.banked([]) == 0
  end

  defp transitions(out), do: for({:transition, t} <- out, do: t)
end
