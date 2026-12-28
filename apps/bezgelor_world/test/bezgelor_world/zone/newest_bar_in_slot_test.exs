defmodule BezgelorWorld.Zone.NewestBarInSlotTest.TakeOff do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:take_off, {player, spell4_id}, _ctx), do: [{:remove_aura, player, spell4_id}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Zone.NewestBarInSlotTest do
  @moduledoc """
  Two lasting ActionBarSet effects in one bar slot: the client shows the bar it was sent last, so a press
  of a button is read from that bar (`PlayerAuras.shown_bar/2`), whatever the order of the auras' ids. The
  bars are "Project Fears" (26722, set 138, four buttons) and "Instruct XAS" (26544, set 131, three), both
  in the floating slot (7).

  Two that a player can meet: the uniform of Dicey Deliveries (76240, set 1574) and the Snowblower Power Suit
  of Snowblower Stoppage (80397, set 1646 for an Exile), both Winterfest dailies of Thayd, whose bars stand in
  the action bar's place (slot 0).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.PlayerProperties
  alias BezgelorWorld.Zone.{Mounts, Pets, PlayerAuras}

  @guid 0x2000_0001
  @slot 7
  @fears 26_722
  @fears_bar 138
  @instruct 26_544
  @instruct_bar 131
  # The fourth button: set 138 has one, set 131 has none.
  @fourth 3

  @uniform 76_240
  @uniform_bar 1_574
  @suit 80_397
  @suit_bar 1_646
  # The fifth button: set 1574 has one ("Remove the Outfit"), set 1646 has three buttons.
  @fifth 4
  # Artillerybot, and the bots' bar: its fourth button is a spell (41693), set 1646 has none there.
  @artillerybot 42_814
  @bot_bar 299
  @pet_slot 1
  # The slot of the suit and of the uniform, the VehicleBar: their rows' slot word is 1.
  @vehicle_slot 0
  # Thayd's own Snowblower Power Suit (72523), and "Storm the Gates"' rocket bike with its one button.
  @thayd_suit 83_529
  @rocket_bike 39_310
  @bike_bar 320
  # A mount without a bar.
  @plain_mount 2_823

  defp aura(spell4_id, id, set, extra \\ %{}) do
    Map.merge(
      %{
        effect_unique_id: id,
        effect_id: 1,
        spell4_id: spell4_id,
        type: 23,
        cc_state: nil,
        caster_guid: @guid,
        cast_id: id,
        duration: 0,
        action_bar: %{shortcut_set: @slot, set_id: set}
      },
      extra
    )
  end

  defp add(info, aura, now) do
    {info, out, _} = PlayerAuras.apply(info, @guid, aura, now)
    {info, sent(out)}
  end

  defp remove(info, spell4_id) do
    {info, out, _} = PlayerAuras.remove(info, @guid, {:spell4, spell4_id}, :removed)
    {info, sent(out)}
  end

  # The sets shown in the slot by the packets, in order (0 hides it).
  defp sent(out) do
    for packet <- out, {:server_show_action_bar, bin} <- [opcode_and_payload(packet)] do
      {:ok, @slot, reader} = PacketReader.read_bits(PacketReader.new(bin), 4)
      {:ok, set, _reader} = PacketReader.read_bits(reader, 14)
      set
    end
  end

  defp opcode_and_payload({_to, opcode, bin}), do: {opcode, bin}
  defp opcode_and_payload({opcode, bin}), do: {opcode, bin}

  defp new,
    do: %{
      auras: %{},
      vitals: %{},
      properties: PlayerProperties.base(1, 6),
      character: %{class: 1}
    }

  test "the bar put up last is the one pressed, and the older one is back when it ends" do
    {info, [@fears_bar]} = add(new(), aura(@fears, 1, @fears_bar), 0)
    {both, [@instruct_bar]} = add(info, aura(@instruct, 2, @instruct_bar), 10)
    assert PlayerAuras.shown_bar(both, @slot) == @instruct_bar

    {left, [@fears_bar]} = remove(both, @instruct)
    assert PlayerAuras.shown_bar(left, @slot) == @fears_bar
    assert {_, [0]} = remove(left, @fears)
  end

  test "the older bar's end leaves the bar on show as it is" do
    {info, _} = add(new(), aura(@fears, 1, @fears_bar), 0)
    {both, _} = add(info, aura(@instruct, 2, @instruct_bar), 10)

    {left, sets} = remove(both, @fears)
    assert Enum.uniq(sets) == [@instruct_bar], "no other set, and no hide, in between"
    assert PlayerAuras.shown_bar(left, @slot) == @instruct_bar
  end

  test "an aura cast again brings its bar to the front, on show and for the press" do
    {info, _} = add(new(), aura(@fears, 1, @fears_bar), 0)
    {info, _} = add(info, aura(@instruct, 2, @instruct_bar), 10)
    {again, sets} = add(info, aura(@fears, 3, @fears_bar), 20)

    assert List.last(sets) == @fears_bar
    assert Enum.uniq(sets) == [@fears_bar], "the other bar does not show in between"
    assert PlayerAuras.shown_bar(again, @slot) == @fears_bar
  end

  test "an effect that lands late counts from when it landed, not from its id" do
    # No bar spell does this today (an effect gets its id as it lands); the rule must not depend on it.
    {info, _} = add(new(), aura(@instruct, 2, @instruct_bar), 10)
    {both, [@fears_bar]} = add(info, aura(@fears, 1, @fears_bar), 500)
    assert PlayerAuras.shown_bar(both, @slot) == @fears_bar
  end

  test "with many auras too, whose map has no order" do
    auras =
      for id <- 1..80, into: %{} do
        {id, aura(id, id, 200 + id, %{applied_at: rem(id * 37, 80)})}
      end

    newest = Enum.find(1..80, &(rem(&1 * 37, 80) == 79))
    assert PlayerAuras.shown_bar(%{auras: auras}, @slot) == 200 + newest
  end

  for {first, second, answer} <- [{@fears, @instruct, :none}, {@instruct, @fears, :cast}] do
    test "in a zone: #{second} over #{first}, the fourth button answers #{answer}" do
      zone = start_zone()
      conn = connection()
      guid = enter(zone, conn)
      collect_packets(300)

      for spell <- [unquote(first), unquote(second)] do
        Instance.cast_spell(zone, guid, %{
          spell4_id: spell,
          target_id: guid,
          user_initiated: false
        })

        set = if spell == @fears, do: @fears_bar, else: @instruct_bar
        assert set in sent(collect_packets(500)), "bar #{set} is not shown"
      end

      button = %{set: @slot, index: @fourth, target: guid, position: nil, client_cast_id: 1}
      assert Instance.bar_button(zone, guid, button) == unquote(answer)
    end
  end

  for {older, newer} <- [{@uniform, @suit}, {@suit, @uniform}] do
    test "Winterfest's uniform and power suit: #{newer} put on over #{older}, then taken off" do
      zone =
        start_zone(scripts: [{:map, :all, BezgelorWorld.Zone.NewestBarInSlotTest.TakeOff, nil}])

      guid = enter(zone, connection())
      collect_packets(300)

      # Both bars are sent in the action bar's place: a press comes from there.
      assert {@vehicle_slot, older_set} = put_on(zone, guid, unquote(older))
      assert answer(zone, guid, @vehicle_slot) == answer_of(older_set)
      assert {@vehicle_slot, newer_set} = put_on(zone, guid, unquote(newer))

      # Neither takes the other off (Spell4Aura gives them no stack group in common).
      assert worn(zone, guid) == Enum.sort([@uniform, @suit])

      # The bar shown last answers.
      assert answer(zone, guid, @vehicle_slot) == answer_of(newer_set)
      collect_packets(500)

      :ok = trigger(zone, "TakeOff", :on_signal, [:take_off, {guid, unquote(newer)}])
      assert eventually(fn -> worn(zone, guid) == [unquote(older)] end, 3_000), "taken off"

      # The older bar is on show again, and answers.
      shown = for {@vehicle_slot, set} <- shown(collect_packets(500)), do: set
      assert List.last(shown) == older_set
      assert answer(zone, guid, @vehicle_slot) == answer_of(older_set)
      assert script_errors(zone) == []
    end
  end

  test "an engineer's bot bar and the power suit's have a slot each, each answers, and the bots' stays after the suit" do
    # (the zone runs only the scripts it is given: here the suit's "Remove Power Suit")
    button = {:spell, [80_398, 83_760], BezgelorWorld.Scripts.SnowblowerSuit, nil}
    zone = start_zone(scripts: [button])
    guid = enter(zone, connection(), character: [class: 2, level: 20])
    cast(zone, guid, @artillerybot)
    assert eventually(fn -> Pets.shown_bar(info(zone, guid), @pet_slot) == @bot_bar end, 5_000)
    collect_packets(500)

    {slot, @suit_bar} = put_on(zone, guid, @suit)
    assert slot == @vehicle_slot
    assert Pets.shown_bar(info(zone, guid), @pet_slot) == @bot_bar
    assert press(zone, guid, @pet_slot, @fourth) == :cast
    assert press(zone, guid, slot, @fourth) == :none
    # (its first button is a jet boost)
    assert press(zone, guid, slot, 0) == :cast

    assert press(zone, guid, slot, 2) == :cast
    assert eventually(fn -> not wears?(zone, guid, @suit) end, 3_000), "the suit is still on"
    shown = shown(collect_packets(500))
    assert List.last(for {^slot, set} <- shown, do: set) == 0
    # Nothing takes the bots' bar away, and its buttons go on answering.
    assert for({@pet_slot, set} <- shown, do: set) -- [@bot_bar] == []
    assert Pets.shown_bar(info(zone, guid), @pet_slot) == @bot_bar
    assert press(zone, guid, @pet_slot, @fourth) == :cast
  end

  test "an Exile takes off either power suit with the bar's last button" do
    # Thayd has both suits (70902 and 72523), and both show an Exile set 1646, whose third button is "Remove
    # Power Suit" (83760). The action bar is away until the suit is off.
    # (the zone runs only the scripts it is given)
    button = {:spell, [80_398, 83_760], BezgelorWorld.Scripts.SnowblowerSuit, nil}

    for suit <- [@suit, @thayd_suit] do
      zone = start_zone(scripts: [button])
      guid = enter(zone, connection())
      collect_packets(300)
      assert {@vehicle_slot, @suit_bar} = put_on(zone, guid, suit)
      assert press(zone, guid, @vehicle_slot, 2) == :cast
      assert eventually(fn -> not wears?(zone, guid, suit) end, 3_000), "#{suit} is still on"
      assert List.last(for {@vehicle_slot, set} <- shown(collect_packets(500)), do: set) == 0
    end
  end

  test "a ride's bar covers the power suit's, answers while it lasts, and gives the slot back" do
    zone = start_zone()
    guid = enter(zone, connection())
    collect_packets(300)
    assert {@vehicle_slot, @suit_bar} = put_on(zone, guid, @suit)
    # The second button: set 1646 has one, the rocket bike's set 320 has only a first.
    assert press(zone, guid, @vehicle_slot, 1) == :cast

    cast(zone, guid, @rocket_bike)
    assert eventually(fn -> info(zone, guid).mount != nil end, 5_000), "mounted"

    assert List.last(for {@vehicle_slot, set} <- shown(collect_packets(500)), do: set) ==
             @bike_bar

    assert press(zone, guid, @vehicle_slot, 1) == :none

    Instance.dismount(zone, guid)
    assert eventually(fn -> info(zone, guid).mount == nil end, 5_000), "dismounted"

    assert List.last(for {@vehicle_slot, set} <- shown(collect_packets(500)), do: set) ==
             @suit_bar

    assert press(zone, guid, @vehicle_slot, 1) == :cast
  end

  for {way, suit?} <- [{:logout, false}, {:zone_change, false}, {:zone_change, true}] do
    test "leaving on the rocket bike (#{way}#{if suit?, do: ", a suit under it"}) hides its bar, once" do
      zone = start_zone()
      guid = enter(zone, connection())
      collect_packets(300)
      if unquote(suit?), do: put_on(zone, guid, @suit)

      cast(zone, guid, @rocket_bike)
      assert eventually(fn -> info(zone, guid).mount != nil end, 5_000), "mounted"
      assert {@vehicle_slot, @bike_bar} in shown(collect_packets(500)), "the bike's bar is not shown"

      leave(unquote(way), zone, guid)
      assert shown(collect_packets(500)) == [{@vehicle_slot, 0}]
    end
  end

  test "leaving on a mount with no bar hides nothing" do
    zone = start_zone()
    guid = enter(zone, connection())
    cast(zone, guid, @plain_mount)
    assert eventually(fn -> info(zone, guid).mount != nil end, 5_000), "mounted"
    collect_packets(500)

    leave(:zone_change, zone, guid)
    assert shown(collect_packets(500)) == []
  end

  test "another player's ride leaves the bar of the one who goes, and of the one who stays, alone" do
    zone = start_zone()
    rider = enter(zone, connection())
    other = enter(zone, connection(), id: 2)
    cast(zone, rider, @rocket_bike)
    assert eventually(fn -> info(zone, rider).mount != nil end, 5_000), "mounted"
    collect_packets(500)

    leave(:zone_change, zone, other)
    assert shown(collect_packets(500)) == []
    assert Mounts.ride_bar(info(zone, rider), @vehicle_slot) == @bike_bar
  end

  defp leave(:logout, zone, guid), do: Instance.leave(zone, guid)
  defp leave(:zone_change, zone, guid), do: assert({:ok, _entity, _spells} = Instance.transfer_out(zone, guid))

  defp wears?(zone, guid, spell4_id),
    do: Enum.any?(Map.values(info(zone, guid)[:auras] || %{}), &(&1.spell4_id == spell4_id))

  # Put on a suit: its spell is a ClientSideInteraction, whose window the client answers yes. The slot and set
  # of its bar, as sent.
  defp put_on(zone, guid, spell4_id) do
    set = if spell4_id == @uniform, do: @uniform_bar, else: @suit_bar
    cast(zone, guid, spell4_id)
    <<cast_id::little-32, _::binary>> = await_spell_start(spell4_id, 2_000)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)

    bars = shown(collect_packets(1_000))
    bar = Enum.find(bars, &match?({_slot, ^set}, &1))
    assert bar, "bar #{set} is not shown: #{inspect(bars)}"
    {slot, _set} = bar
    assert List.last(for {^slot, set} <- bars, do: set) == set
    bar
  end

  defp cast(zone, guid, spell4_id) do
    Instance.cast_spell(zone, guid, %{
      spell4_id: spell4_id,
      target_id: guid,
      user_initiated: false
    })
  end

  # The set a press in the slot is read from, and what the fifth button answers.
  defp answer(zone, guid, slot),
    do: {PlayerAuras.shown_bar(info(zone, guid), slot), press(zone, guid, slot, @fifth)}

  defp answer_of(@uniform_bar), do: {@uniform_bar, :cast}
  defp answer_of(@suit_bar), do: {@suit_bar, :none}

  defp press(zone, guid, slot, index) do
    button = %{set: slot, index: index, target: guid, position: nil, client_cast_id: 1}
    Instance.bar_button(zone, guid, button)
  end

  defp worn(zone, guid) do
    auras = Map.values(info(zone, guid)[:auras] || %{})
    for(%{spell4_id: id} when id in [@uniform, @suit] <- auras, uniq: true, do: id) |> Enum.sort()
  end

  defp info(zone, guid) do
    pid = BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, zone)
    :sys.get_state(pid).player_info[guid]
  end

  # Each ServerShowActionBar, as `{slot, set}` (set 0 hides the slot).
  defp shown(packets) do
    for {:server_show_action_bar, bin} <- packets do
      {:ok, slot, reader} = PacketReader.read_bits(PacketReader.new(bin), 4)
      {:ok, set, _reader} = PacketReader.read_bits(reader, 14)
      {slot, set}
    end
  end
end
