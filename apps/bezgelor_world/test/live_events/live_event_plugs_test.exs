defmodule BezgelorWorld.LiveEvents.PlugsTest do
  @moduledoc """
  Who has the plugs of a live event (docs/design/live-events.md, "The city plugs"), in a zone: a player
  who comes in near them, one who is inside when the event begins or ends, one who comes near later,
  one who leaves and comes back; never one of another world or of an instance, and never twice.

  The rows are the test's own (`LivePlugWire.put_rows/1`), on a world nobody else uses. What a real
  login and a real teleport send is `test/e2e/live_event_plugs_session_test.exs`; the committed rows
  are `live_event_plugs_data_test.exs`.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.LivePlugWire
  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.LiveEvents.SafeSpots

  @event "winterfest"
  @inside {3700.0, 0.0, -1650.0}
  @far {-3000.0, 0.0, 5000.0}

  setup do
    quiet_events()
    world = 970_000 + System.unique_integer([:positive])

    put_rows(%{
      @event => [
        row(world, 1976, 3245, 63, {3520, -1760, 3776, -1568}),
        row(world, 1970, 3242, 62, {3776, -1728, 4000, -1504}),
        # The rows of another world of the same event.
        row(world + 1_000_000, 2293, 3244, 63, {3520, -1760, 3776, -1568})
      ]
    })

    {:ok, world: world}
  end

  defp row(world, socket, plug, flags, area),
    do: %{world_id: world, socket_id: socket, plug_id: plug, flags: flags, area: area, units: []}

  @rows [{1970, 3242, 62}, {1976, 3245, 63}]

  # What each connection was sent: the tagged packets of one connection.
  defp client(tag) do
    test = self()

    connection(
      spawn_link(fn ->
        relay = fn relay ->
          receive do
            {:sent, op, data, verdict} -> send(test, {tag, op, data, verdict})
            {:teleport_to, location} -> send(test, {tag, :moved, location})
            _ -> :ok
          end

          relay.(relay)
        end

        relay.(relay)
      end)
    )
  end

  # Every packet `tag` gets in `ms`: a second and a half is past the zone's next look (once a second).
  defp sent(tag, ms \\ 1_600) do
    Process.sleep(ms)
    drain(tag)
  end

  defp drain(tag) do
    receive do
      {^tag, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        [{op, data} | drain(tag)]
    after
      0 -> []
    end
  end

  defp ups(plugs), do: Enum.sort(for {:up, _guid, row} <- plugs, do: row)
  defp guids(plugs), do: Enum.sort(for {:up, guid, _row} <- plugs, do: guid)
  defp downs(plugs), do: Enum.sort(for {:down, guid} <- plugs, do: guid)

  test "a player who comes in while the event is on gets each row once, with the row's own flags",
       %{
         world: world
       } do
    :ok = LiveEvents.override(@event, :on)
    zone = start_zone(world_id: world)
    enter(zone, client(:a), position: @inside)

    got = plugs(sent(:a, 2_600))
    assert ups(got) == @rows
    assert downs(got) == []
    assert length(Enum.uniq(guids(got))) == 2
  end

  test "with the event off nobody gets any, and an unknown override changes nothing", %{
    world: world
  } do
    zone = start_zone(world_id: world)
    enter(zone, client(:a), position: @inside)
    assert plugs(sent(:a)) == []

    # The control: the same player gets them when it goes on.
    :ok = LiveEvents.override(@event, :on)
    assert ups(plugs(sent(:a, 500))) == @rows
  end

  test "what the map entry sent is not sent again", %{world: world} do
    :ok = LiveEvents.override(@event, :on)
    zone = start_zone(world_id: world)

    enter(zone, client(:a), position: @inside, character: %{live_plugs: LiveEvents.plugs(world)})
    assert plugs(sent(:a, 2_600)) == []

    # The control: the zone knows it has them, and takes them away.
    :ok = LiveEvents.override(@event, :off)
    known = for {socket, _, _} <- @rows, do: BezgelorWorld.LiveEvents.Plugs.guid(socket)
    assert downs(plugs(sent(:a, 500), known)) == Enum.sort(known)
  end

  test "the event begins, ends and begins again with two players inside: both see it, at once", %{
    world: world
  } do
    zone = start_zone(world_id: world)
    one = enter(zone, client(:a), id: 7_711, position: @inside)
    two = enter(zone, client(:b), id: 7_712, position: @inside)
    assert one != two
    assert plugs(sent(:a, 300)) == []
    assert plugs(sent(:b, 0)) == []

    :ok = LiveEvents.override(@event, :on)
    a = plugs(sent(:a, 500))
    b = plugs(sent(:b, 0))
    assert ups(a) == @rows
    assert ups(b) == @rows

    :ok = LiveEvents.override(@event, :off)
    assert downs(plugs(sent(:a, 500), guids(a))) == guids(a)
    assert downs(plugs(sent(:b, 0), guids(b))) == guids(b)

    # Nothing more comes on the zone's own looks, and the second time is like the first.
    assert plugs(sent(:a), guids(a)) == []
    :ok = LiveEvents.override(@event, :on)
    assert ups(plugs(sent(:a, 500))) == @rows
    assert ups(plugs(sent(:b, 0), guids(b))) == @rows
  end

  test "the event ended while the player was loading: what its map entry sent is taken away", %{
    world: world
  } do
    :ok = LiveEvents.override(@event, :on)
    held = LiveEvents.plugs(world)
    assert length(held) == 2
    zone = start_zone(world_id: world)
    :ok = LiveEvents.override(@event, :off)

    enter(zone, client(:a), position: @inside, character: %{live_plugs: held})
    known = for %{socket_id: socket} <- held, do: BezgelorWorld.LiveEvents.Plugs.guid(socket)
    assert downs(plugs(sent(:a, 500), known)) == Enum.sort(known)
  end

  test "a player far off gets them when it comes near, once, and keeps them on the way out and back",
       %{world: world} do
    :ok = LiveEvents.override(@event, :on)
    zone = start_zone(world_id: world)
    player = enter(zone, client(:a), position: @far)
    assert plugs(sent(:a)) == []

    # 1,500 m west of the nearer rectangle: in reach, well outside the client's view (1,024 m).
    move(zone, player, {2020.0, 0.0, -1650.0})
    got = plugs(sent(:a))
    assert ups(got) == @rows

    move(zone, player, @far)
    assert plugs(sent(:a), guids(got)) == []
    move(zone, player, @inside)
    assert plugs(sent(:a), guids(got)) == []

    # The control: far off again, it still loses them when the event ends.
    move(zone, player, @far)
    :ok = LiveEvents.override(@event, :off)
    assert downs(plugs(sent(:a, 500), guids(got))) == guids(got)
  end

  test "a player who leaves and comes back gets them again", %{world: world} do
    :ok = LiveEvents.override(@event, :on)
    zone = start_zone(world_id: world)
    player = enter(zone, client(:a), position: @inside)
    assert ups(plugs(sent(:a, 300))) == @rows

    {:ok, _entity, _spells} = Instance.transfer_out(zone, player)
    assert plugs(sent(:a, 300)) == []
    enter(zone, client(:a), position: @inside)
    assert ups(plugs(sent(:a))) == @rows
  end

  test "never in another world, never in an instance of the same one", %{world: world} do
    :ok = LiveEvents.override(@event, :on)
    other = start_zone(world_id: world + 1)
    instance = start_zone(world_id: world, instance_id: 2)
    home = start_zone(world_id: world)

    enter(other, client(:other), id: 7_721, position: @inside)
    enter(instance, client(:instance), id: 7_722, position: @inside)
    enter(home, client(:home), id: 7_723, position: @inside)

    home = plugs(sent(:home))
    assert ups(home) == @rows
    assert plugs(sent(:other, 0)) == []
    assert plugs(sent(:instance, 0)) == []

    :ok = LiveEvents.override(@event, :off)
    assert downs(plugs(sent(:home, 500), guids(home))) == guids(home)
    assert plugs(sent(:other, 0), guids(home)) == []
    assert plugs(sent(:instance, 0), guids(home)) == []
  end

  describe "somebody who stands where a plug puts something solid" do
    # One listed place: the cell of 2 m at x 3700..3702, z -1650..-1648, for feet at -1 to 0.5.
    @spot {3718.5, 0.0, -1685.5}
    @in_the_bed {3700.5, 0.0, -1649.0}
    @beside_it {3702.5, 0.0, -1649.0}

    defp spots(flags),
      do: %{
        "cell" => 2,
        "sockets" => %{
          "1976" => %{
            "flags" => flags,
            "targets" => [Tuple.to_list(@spot)],
            "places" => [[-825, 1850, 1850, -1.0, 0.5, 0]]
          }
        }
      }

    defp bed(world, flags, area \\ {3520, -1760, 3776, -1568}),
      do: put_rows(%{@event => [row(world, 1976, 3245, 63, area)]}, spots(flags))

    test "is taken to the free place when the event begins, before the plug comes; who stands beside it stays",
         %{world: world} do
      bed(world, 63)
      zone = start_zone(world_id: world)
      enter(zone, client(:in), id: 7_731, position: @in_the_bed)
      enter(zone, client(:beside), id: 7_732, position: @beside_it)
      Process.sleep(300)
      refute_received {:in, :moved, _}

      :ok = LiveEvents.override(@event, :on)
      assert_receive {:in, :moved, %{world_id: ^world, position: @spot} = move}, 1_000
      # By the full world change, as at a login, not in place (`Teleport.in_world?/2`).
      assert move[:world_change] == true
      assert ups(plugs(sent(:in, 500))) == [{1976, 3245, 63}]
      # The other one had its plugs, so its place was looked at too.
      assert ups(plugs(sent(:beside, 0))) == [{1976, 3245, 63}]
      refute_received {:beside, :moved, _}
      refute_received {:in, :moved, _}

      # It ends, and its own ground with it. Neither is on a listed place that only the plug makes: both stay.
      :ok = LiveEvents.override(@event, :off)
      assert [_] = downs(plugs(sent(:beside), [LiveEvents.Plugs.guid(1976)]))
      for tag <- [:in, :beside], do: refute_received({^tag, :moved, _})
    end

    test "is taken there from outside the district too: the list alone decides", %{world: world} do
      # The place is 10 m east of the district; its props hang over it.
      bed(world, 63, {3520, -1760, 3690, -1568})
      zone = start_zone(world_id: world)
      enter(zone, client(:in), id: 7_731, position: @in_the_bed)
      :ok = LiveEvents.override(@event, :on)
      assert_receive {:in, :moved, %{world_id: ^world, position: @spot}}, 3_000

      saved = %{world_id: world, zone_id: 1, position: @in_the_bed, rotation: {0.0, 0.0, 0.0}}
      assert %{position: @spot} = SafeSpots.arrival(saved)
    end

    test "is taken there with everybody else on it, each once", %{world: world} do
      bed(world, 63)
      zone = start_zone(world_id: world)
      enter(zone, client(:one), id: 7_731, position: @in_the_bed)
      enter(zone, client(:two), id: 7_732, position: @in_the_bed)
      :ok = LiveEvents.override(@event, :on)
      Process.sleep(2_000)

      for tag <- [:one, :two] do
        assert_received {^tag, :moved, %{position: @spot}}
        refute_received {^tag, :moved, _}
      end
    end

    # The in-place move right after a wake crashed the real client (`BezgelorWorld.Zone.DeathHooks`).
    test "and is dead: once it lives again there, by a whole world change, and not before", %{
      world: world
    } do
      bed(world, 63)
      zone = start_zone(world_id: world)
      BezgelorWorld.Ability.Wallet.set_memory(7_733, 1_000_000)
      player = enter(zone, client(:in), id: 7_733, position: @in_the_bed)
      assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
      :ok = LiveEvents.override(@event, :on)
      Process.sleep(2_500)
      refute_received {:in, :moved, _}
      assert ups(plugs(drain(:in))) == [{1976, 3245, 63}]

      Instance.resurrect(zone, player, BezgelorWorld.Death.flag(:wake_here))
      assert_receive {:in, :moved, %{position: @spot} = move}, 3_000
      assert move[:world_change] == true
      # Asked for again (this connection moves nobody), it is still the whole one.
      assert_receive {:in, :moved, %{position: @spot} = again}, 5_000
      assert again[:world_change] == true
    end

    test "and dies there before its move went through: then by a whole world change too", %{
      world: world
    } do
      bed(world, 63)
      zone = start_zone(world_id: world)
      BezgelorWorld.Ability.Wallet.set_memory(7_734, 1_000_000)
      player = enter(zone, client(:in), id: 7_734, position: @in_the_bed)
      :ok = LiveEvents.override(@event, :on)
      assert_receive {:in, :moved, %{position: @spot} = move}, 1_000
      assert move[:world_change] == true

      assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
      Process.sleep(4_500)
      refute_received {:in, :moved, _}

      Instance.resurrect(zone, player, BezgelorWorld.Death.flag(:wake_here))
      assert_receive {:in, :moved, %{position: @spot} = move}, 3_000
      assert move[:world_change] == true
    end

    test "and woke a moment before the event began: by a whole world change, asked for once", %{
      world: world
    } do
      bed(world, 63)
      zone = start_zone(world_id: world)
      BezgelorWorld.Ability.Wallet.set_memory(7_735, 1_000_000)
      player = enter(zone, client(:in), id: 7_735, position: @in_the_bed)
      assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
      Process.sleep(1_500)
      Instance.resurrect(zone, player, BezgelorWorld.Death.flag(:wake_here))
      :ok = LiveEvents.override(@event, :on)
      assert_receive {:in, :moved, %{position: @spot} = move}, 1_000
      assert move[:world_change] == true
      Process.sleep(1_500)
      refute_received {:in, :moved, _}
    end

    test "and rides a taxi: not during the flight, and not where it landed", %{world: world} do
      bed(world, 63)
      zone = start_zone(world_id: world)
      player = enter(zone, client(:in), position: @in_the_bed)
      {:ok, _taxi} = Instance.board_taxi(zone, player, BezgelorWorld.Taxi.vehicle(world))
      :ok = LiveEvents.override(@event, :on)
      Process.sleep(1_500)
      refute_received {:in, :moved, _}
      assert ups(plugs(drain(:in))) == [{1976, 3245, 63}]

      :ok = Instance.land_taxi(zone, player, @beside_it, {0.0, 0.0, 0.0})
      move(zone, player, @beside_it)
      Process.sleep(1_500)
      refute_received {:in, :moved, _}
    end

    test "came in while the event began: is taken off the place it loaded onto", %{world: world} do
      bed(world, 63)
      zone = start_zone(world_id: world)
      :ok = LiveEvents.override(@event, :on)
      # (its map entry was sent before that: no plugs, and its saved place)
      enter(zone, client(:in), position: @in_the_bed, character: %{live_plugs: []})
      assert_receive {:in, :moved, %{position: @spot}}, 1_000
      assert ups(plugs(sent(:in, 500))) == [{1976, 3245, 63}]
    end

    test "walked up to it later: nobody is moved off a place beside the props", %{world: world} do
      bed(world, 63)
      zone = start_zone(world_id: world)
      player = enter(zone, client(:in), position: @beside_it)
      :ok = LiveEvents.override(@event, :on)
      Process.sleep(300)
      # The cells are coarser than the props: a step into one is no reason to be moved.
      move(zone, player, @in_the_bed)
      assert ups(plugs(sent(:in, 2_500))) == [{1976, 3245, 63}]
      refute_received {:in, :moved, _}
    end

    test "stays where a list was worked out for other flags than the plug's row has", %{
      world: world
    } do
      bed(world, 62)
      zone = start_zone(world_id: world)
      enter(zone, client(:in), position: @in_the_bed)
      :ok = LiveEvents.override(@event, :on)
      assert ups(plugs(sent(:in, 500))) == [{1976, 3245, 63}]
      refute_received {:in, :moved, _}
    end

    test "logs in, or comes from elsewhere, at the free place, only while the event is on", %{
      world: world
    } do
      bed(world, 63)
      saved = %{world_id: world, zone_id: 1, position: @in_the_bed, rotation: {0.0, 0.0, 0.0}}
      come = &elem(BezgelorWorld.Instances.destination(%{}, &1), 1).position
      login = &elem(BezgelorWorld.Instances.login_spawn(%{id: 1, name: "One"}, &1), 0).position

      assert {login.(saved), come.(saved)} == {@in_the_bed, @in_the_bed}
      :ok = LiveEvents.override(@event, :on)
      assert {login.(saved), come.(saved)} == {@spot, @spot}

      for place <- [@beside_it, {3700.5, 1.0, -1649.0}, {3700.5, 0.0, -1650.5}] do
        beside = %{saved | position: place}
        assert {login.(beside), come.(beside)} == {place, place}
      end

      # A GM goes where the command says; another world has no such place.
      assert come.(Map.put(saved, :source, :gm)) == @in_the_bed
      assert login.(%{saved | world_id: world + 1}) == @in_the_bed

      :ok = LiveEvents.override(@event, :off)
      assert {login.(saved), come.(saved)} == {@in_the_bed, @in_the_bed}
    end
  end

  test "a wrong row in the file of safe spots stops no zone and no login: the rest of it holds",
       %{
         world: world
       } do
    whole = [-825, 1850, 1850, -1.0, 0.5, 0]

    put_rows(%{@event => [row(world, 1976, 3245, 63, {3520, -1760, 3776, -1568})]}, %{
      "cell" => 2,
      "sockets" => %{
        "x" => %{},
        "1976" => %{
          "flags" => 63,
          "targets" => [[3718.5, 0.0, -1685.5]],
          "places" => [[-825, 1860, 1860, -1.0, 0.5, 99_999], whole]
        }
      }
    })

    zone = start_zone(world_id: world)
    enter(zone, client(:a), position: @inside)
    :ok = LiveEvents.override(@event, :on)
    assert ups(plugs(sent(:a, 500))) == [{1976, 3245, 63}]

    saved = %{
      world_id: world,
      zone_id: 1,
      position: {3700.5, 0.0, -1649.0},
      rotation: {0.0, 0.0, 0.0}
    }

    {spawn, _} = BezgelorWorld.Instances.login_spawn(%{id: 1, name: "One"}, saved)
    assert spawn.position == {3718.5, 0.0, -1685.5}
  end

  test "only the event that owns the rows brings them", %{world: world} do
    others = for %{id: id} <- LiveEvents.definitions(), id != @event, do: id
    assert others != []
    for id <- others, do: :ok = LiveEvents.override(id, :on)
    zone = start_zone(world_id: world)
    enter(zone, client(:a), position: @inside)
    assert plugs(sent(:a)) == []

    :ok = LiveEvents.override(@event, :on)
    assert ups(plugs(sent(:a, 500))) == @rows
  end
end
