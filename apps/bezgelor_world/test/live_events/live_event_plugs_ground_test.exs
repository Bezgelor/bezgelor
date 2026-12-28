defmodule BezgelorWorld.LiveEvents.PlugsGroundTest do
  @moduledoc """
  A plug goes (docs/design/live-events.md, "The city plugs"). The client does not let a player fall who stands still on
  its ground: it hangs in the air. So whoever stood on a place that only the plug makes, its ground or a prop of its, is taken
  to the city's floor, by a full world change, once; and so is who logged out up there and comes in when it is gone. The
  list of those places alone decides.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.LivePlugWire

  alias BezgelorCore.Entity
  alias BezgelorWorld.{Instances, LiveEvents}
  alias BezgelorWorld.LiveEvents.Plugs
  alias BezgelorWorld.Zone.LiveEventPlugs

  @event "winterfest"
  @world 22
  @row %{
    world_id: @world,
    socket_id: 2293,
    plug_id: 3244,
    flags: 63,
    area: {0, 0, 32, 32},
    units: []
  }
  @near [4.0, 0.0, 4.0]
  @spot {4.0, 0.0, 4.0}

  # The list of what the plug leaves behind: a hill, its top far off, a rock outside the rectangle.
  @spots %{
    "cell" => 2,
    "sockets" => %{
      "2293" => %{
        "plug_id" => 3244,
        "flags" => 63,
        "targets" => [[28.0, 0.0, 28.0], @near, [-19.0, 0.0, 9.0]],
        "places" => [
          [13, 13, 13, 11.0, 14.0, 0],
          [3, 3, 3, 11.0, 14.0, 1],
          [4, -11, -10, 2.0, 4.0, 2]
        ]
      }
    }
  }
  @hill {7.0, 12.0, 7.0}
  @hilltop {27.0, 12.0, 27.0}
  @far {28.0, 0.0, 28.0}
  @rock {-21.0, 3.0, 9.0}
  @by_the_rock {-19.0, 0.0, 9.0}

  setup do
    quiet_events()
    put_rows(%{@event => [@row]}, %{}, @spots)
    :ok
  end

  defp state(position, info \\ %{}, health \\ 1000) do
    player = %Entity{
      guid: 7,
      type: :player,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: health,
      max_health: 1000
    }

    %{
      instance_id: 1,
      zone_id: @world,
      entities: %{7 => player},
      player_info: %{7 => Map.merge(%{connection: self(), character: %{}}, info)}
    }
  end

  defp at(state, position), do: put_in(state.entities[7].position, position)
  defp health(state, health), do: put_in(state.entities[7].health, health)

  # The zone's look with the event on or off, and what the player's connection got: `{state, [message]}`.
  defp look(state, mode) do
    :ok = LiveEvents.override(@event, mode)
    state = LiveEventPlugs.sync(state)
    {state, inbox()}
  end

  defp inbox do
    receive do
      {:"$gen_cast", {:send_packet, op, data}} ->
        for({kind, _} <- [first(plugs([{op, data}], [Plugs.guid(2293)]))], do: kind) ++ inbox()

      {:teleport_to, location} ->
        [{:moved, location.position, location[:world_change]} | inbox()]
    after
      0 -> []
    end
  end

  defp first([{:up, _, _}]), do: {:up, nil}
  defp first([{:down, _}]), do: {:down, nil}

  @moved {:moved, @spot, true}

  test "who stands on it is taken to that place's spot on the city's floor, after the plug went, once" do
    for info <- [%{}, %{mount: %{}}] do
      {state, [:up]} = look(state(@hill, info), :on)
      {state, got} = look(state, :off)
      assert got == [:down, @moved], inspect(Map.keys(info))
      # The next looks, a second apart, while the world change is on its way.
      assert {state, []} = look(state, :off)
      assert {_, []} = look(state, :off)
    end
  end

  test "who stands on a listed place goes to that place's own spot, also on a prop outside the rectangle and with flags 62" do
    for flags <- [63, 62] do
      put_rows(
        %{@event => [%{@row | flags: flags}]},
        %{},
        put_in(@spots, ["sockets", "2293", "flags"], flags)
      )

      for {place, spot} <- [{@hilltop, @far}, {@rock, @by_the_rock}],
          info <- [%{}, %{mount: %{}}] do
        {state, [:up]} = look(state(place, info), :on)
        {state, got} = look(state, :off)
        assert got == [:down, {:moved, spot, true}], "#{flags}: #{inspect(place)}"
        assert {_, []} = look(state, :off)
      end

      # Beside the rock, over it and under it, where the city's floor is.
      for place <- [{-17.0, 3.0, 9.0}, {-21.0, 4.5, 9.0}, {-21.0, 0.0, 9.0}, {-21.0, 3.0, 7.0}] do
        {state, [:up]} = look(state(place), :on)
        assert {_, [:down]} = look(state, :off), "#{flags}: #{inspect(place)}"
      end
    end
  end

  test "a fall off a prop that goes costs nothing, as off the ground that goes" do
    {state, [:up]} = look(state(@rock), :on)
    refute state.player_info[7][:fall_exempt_until]
    {state, _} = look(state, :off)
    assert state.player_info[7].fall_exempt_until > System.monotonic_time(:millisecond)
  end

  test "who logged out up there, or comes from elsewhere, comes in on the city's floor while the plug is not there, and up there while it is" do
    come = &elem(Instances.destination(%{}, &1), 1).position
    login = &elem(Instances.login_spawn(%{id: 1, name: "One"}, &1), 0).position

    saved = fn place ->
      %{world_id: @world, zone_id: 1, position: place, rotation: {0.0, 0.0, 0.0}}
    end

    for {place, spot} <- [{@hilltop, @far}, {@rock, @by_the_rock}] do
      there = saved.(place)
      # Nothing is remembered: the event was never on in this server.
      assert {login.(there), come.(there)} == {spot, spot}
      :ok = LiveEvents.override(@event, :on)
      assert {login.(there), come.(there)} == {place, place}
      :ok = LiveEvents.override(@event, :off)
      assert {login.(there), come.(there)} == {spot, spot}

      # A GM goes where the command says; another world has no such place.
      assert come.(Map.put(there, :source, :gm)) == place
      assert login.(%{there | world_id: @world + 1_000_000}) == place
      assert login.(saved.(spot)) == spot
    end

    for place <- [{9.0, 12.0, 7.0}, {7.0, 0.0, 7.0}, {-17.0, 3.0, 9.0}, {-21.0, 0.0, 9.0}],
        do: assert(login.(saved.(place)) == place, inspect(place))

    # A list for other flags than the row's, or for another plug, counts for nothing.
    for other <- [%{@row | flags: 62}, %{@row | plug_id: 3264}] do
      put_rows(%{@event => [other]}, %{}, @spots)
      assert login.(saved.(@rock)) == @rock
      {state, [:up]} = look(state(@rock), :on)
      assert {_, [:down]} = look(state, :off)
    end
  end

  test "who is on no listed place is not moved, whatever the height, in the district and outside it" do
    for flags <- [63, 62],
        info <- [%{}, %{mount: %{}}],
        place <- [
          {7.0, 0.0, 7.0},
          {7.0, 0.5, 7.0},
          {7.0, -0.5, 7.0},
          {7.0, 10.9, 7.0},
          {7.0, 19.7, 7.0},
          {9.0, 12.0, 7.0},
          {-9.0, 12.0, 7.0},
          {7.0, 12.0, 90.0}
        ] do
      put_rows(
        %{@event => [%{@row | flags: flags}]},
        %{},
        put_in(@spots, ["sockets", "2293", "flags"], flags)
      )

      {state, [:up]} = look(state(place, info), :on)
      {state, got} = look(state, :off)
      assert got == [:down], "#{flags}: #{inspect(place)}"
      # Nothing is left over for a later climb.
      assert {_, []} = look(at(state, @hill), :off)
    end
  end

  test "the dead: once they live again there, and not where they woke on the city's ground or elsewhere" do
    for {wakes, moved?} <- [
          {@hill, true},
          {{9.0, 0.0, 9.0}, false},
          {{-90.0, 12.0, 7.0}, false}
        ] do
      {state, [:up]} = look(state(@hill, %{}, 0), :on)
      {state, [:down]} = look(state, :off)
      {state, []} = look(state, :off)
      {state, got} = state |> at(wakes) |> health(1000) |> look(:off)
      assert got == if(moved?, do: [@moved], else: []), inspect(wakes)
      # Nothing is left over for a later climb.
      unless moved?, do: assert({_, []} = look(at(state, @hill), :off))
    end
  end

  test "a taxi's rider: not in flight, and not where it was set down" do
    {state, [:up]} = look(state(@hill, %{taxi: %{}}), :on)
    {state, [:down]} = look(state, :off)
    {state, []} = state |> at({12.0, 30.0, 12.0}) |> look(:off)
    landed = %{state | player_info: Map.update!(state.player_info, 7, &%{&1 | taxi: nil})}
    {state, []} = landed |> at({20.0, 0.0, 20.0}) |> look(:off)
    assert {_, []} = look(at(state, @hill), :off)
  end

  test "a taxi's rider is not moved where it is set down after the plug went either, whatever the place" do
    for over <- [@hill, @hilltop, @rock] do
      {state, [:up]} = look(state(over, %{taxi: %{}}), :on)
      {state, [:down]} = look(state, :off)
      landed = %{state | player_info: Map.update!(state.player_info, 7, &%{&1 | taxi: nil})}
      assert {_, []} = look(landed, :off)
    end
  end

  test "the event off and on again: who was not moved yet has its ground back, and is moved when it goes again" do
    {state, [:up]} = look(state(@hill, %{}, 0), :on)
    {state, [:down]} = look(state, :off)
    {state, [:up]} = look(state, :on)
    {state, []} = state |> health(1000) |> look(:on)
    assert {_, [:down, @moved]} = look(state, :off)
  end

  test "the event ended while the player was loading onto it" do
    state = state(@hill, %{character: %{live_plugs: [@row]}})
    state = LiveEventPlugs.entered(state, 7)
    assert inbox() == [:down, @moved]
    assert {_, []} = look(state, :off)
  end
end
