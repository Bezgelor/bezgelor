defmodule BezgelorWorld.LiveEvents.PlugsDistrictsTest do
  @moduledoc """
  The districts whose decoration ships (docs/design/live-events.md, "The city plugs"), as committed, one by one.

  A plug with flag 1 raises the ground under everybody's feet, by up to 19 m, and the server keeps the city's
  heights. So whoever stands on the city's ground there must not be left under it: a player who logged out, one
  who is there when the event begins, a unit. When the event ends the ground is gone again: whoever stands on it
  is taken to the city's, and a fall on the way must cost no health; whoever logged out on it comes in on the city's.

  The places are walkable ones of the plain city under each district's raised ground, and of the decorated city
  over the plain one, read from the client's maps.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.LivePlugWire

  alias BezgelorCore.{Entity, Fall}
  alias BezgelorData.Store
  alias BezgelorWorld.{DesignedSpawns, Instances, LiveEvents}
  alias BezgelorWorld.LiveEvents.{Plugs, SafeSpots}
  alias BezgelorWorld.Zone.{FallDamage, LiveEventHooks, LiveEventPlugs}

  @event "winterfest"
  @deg0 {0.0, 0.0, 0.0}

  # The districts with their own ground (flag 1). `under`: places of the plain city under it, `{place, metres under it}`,
  # the deepest of each hill. `over`: places on it, `{place, metres over the plain city}`, the highest first.
  @raised %{
    2293 => %{
      under: [
        {{-3509.5, -885.0, -926.5}, 18.7},
        {{-3537.5, -879.19, -1050.5}, 13.0},
        {{-3408.5, -885.0, -919.5}, 7.1},
        {{-3467.5, -885.0, -1075.5}, 5.2},
        {{-3452.5, -885.0, -1028.5}, 5.2}
      ],
      over: [
        {{-3537.5, -867.99, -1060.5}, 13.4},
        {{-3511.5, -872.29, -917.5}, 12.7},
        {{-3526.5, -870.75, -1038.5}, 10.3},
        {{-3474.5, -874.85, -1069.5}, 10.1}
      ]
    },
    2296 => %{
      under: [
        {{-3752.5, -865.12, -638.5}, 13.8},
        {{-3715.5, -878.12, -777.5}, 12.5},
        {{-3747.5, -865.12, -771.5}, 11.3},
        {{-3718.5, -878.12, -632.5}, 9.4},
        {{-3803.5, -865.12, -650.5}, 7.7}
      ],
      over: [
        {{-3756.5, -851.45, -633.5}, 13.4},
        {{-3715.5, -865.62, -777.5}, 12.5},
        {{-3747.5, -853.81, -771.5}, 11.3},
        {{-3761.5, -854.86, -778.5}, 10.3}
      ]
    },
    2298 => %{
      under: [
        {{-3352.5, -890.62, -752.5}, 7.4},
        {{-3338.5, -887.65, -636.5}, 7.1},
        {{-3372.5, -890.62, -632.5}, 6.4}
      ],
      over: [
        {{-3348.5, -886.92, -749.5}, 8.1},
        {{-3371.5, -882.59, -633.5}, 8.0},
        {{-3337.5, -881.23, -635.5}, 7.5}
      ]
    }
  }

  # Places of the plain city that a prop of the plug fills. The one in 2293 is the strip behind the mall's west wall.
  @filled %{
    1968 => [{3897.5, -842.8, -1912.3}, {3974.3, -811.1, -2064.4}],
    2293 => [{-3536.5, -878.1, -1026.5}]
  }

  # Places on the decoration's props: in the district of Thayd, whose ground stays, on one of its rocks, on a prop at the
  # Court of Judgement and on one over the edge of the rectangle; beside two rectangles of Illium.
  @on_props %{
    1968 => [{3968.0, -839.2, -1892.0}, {3971.0, -808.7, -2056.5}, {3969.0, -840.8, -1888.0}],
    2293 => [{-3403.99, -902.1, -894.5}],
    2298 => [{-3394.0, -884.94, -623.5}]
  }

  # Units on a listed place, each with its place to 0.1 m: a prop stands on them or beside them, in the same cell of
  # 2 m, or the ground rises there by more than 0.3 m.
  @among_the_props %{
    1968 => [
      # Shoppers a challenge counts.
      {47_770, {3857.7, -842.8, -1938.8}},
      {47_785, {3897.5, -842.8, -1912.3}},
      # The Court of Judgement's people.
      {47_915, {3974.3, -811.1, -2064.4}},
      {47_926, {3975.3, -811.1, -2064.6}},
      # Two spiders of a Shade's Eve quest.
      {63_745, {3783.0, -838.8, -1992.4}},
      {63_745, {3846.3, -840.6, -1983.7}}
    ],
    2293 => [
      # An idle janitor behind the props, `@out_of_reach`.
      {53_871, {-3509.2, -885.0, -1005.1}},
      # Shade's Eve units at the mall's teleporters.
      {63_141, {-3494.7, -885.0, -988.2}},
      {63_439, {-3491.2, -885.0, -984.5}}
    ],
    2296 => [
      # Guards and idle janitors.
      {40_522, {-3759.8, -865.1, -693.7}},
      {40_522, {-3807.6, -865.1, -689.9}},
      {53_868, {-3618.8, -878.1, -728.3}},
      {53_868, {-3654.0, -878.1, -788.7}},
      # 0.45 m deep in the snow.
      {53_871, {-3737.5, -878.1, -613.6}},
      # Professor Stephanus, who gives a quest, 0.24 m deep.
      {54_686, {-3620.9, -878.1, -629.0}}
    ],
    2298 => [
      # A dye crate a tradeskill quest asks for, reached from the north.
      {53_449, {-3362.0, -890.6, -746.3}},
      {53_871, {-3358.2, -890.6, -743.5}}
    ]
  }

  # Nobody gets to this one while the plug is there; it has no text, quest, goods or service.
  @out_of_reach [{53_871, {-3509.2, -885.0, -1005.1}}]

  # Units of Shade's Eve in Thayd on a place that only its plug (1976) makes, all year: in the plain city's hill and
  # rubble, or of the crowd that shows during the festival alone. Nobody gets to them outside it.
  @of_the_festival [
    {63_745, {3676.2, -840.2, -1739.3}},
    {65_958, {3673.3, -841.7, -1704.4}},
    {65_980, {3660.6, -841.7, -1706.7}},
    {66_028, {3673.1, -841.7, -1692.8}},
    {66_029, {3653.2, -841.7, -1721.4}},
    {66_030, {3653.6, -841.6, -1693.2}},
    {66_031, {3673.8, -841.7, -1720.7}},
    {66_036, {3706.9, -838.6, -1683.9}},
    {66_082, {3673.2, -841.6, -1710.1}},
    {67_980, {3725.0, -838.0, -1727.9}},
    {67_981, {3744.8, -840.1, -1723.8}},
    {67_983, {3745.6, -838.1, -1722.4}}
  ]

  setup do
    quiet_events()
    :ok
  end

  defp read(name) do
    :bezgelor_data
    |> :code.priv_dir()
    |> Path.join("data/" <> name)
    |> File.read!()
    |> Jason.decode!()
  end

  defp rows do
    {by_event, []} = Plugs.parse(read("designed_live_event_plugs.json"))
    for {@event, worlds} <- by_event, {_world, rows} <- worlds, row <- rows, do: row
  end

  # The sockets of the other events' rows (Shade's Eve: `shades_eve_plaza_test.exs`).
  defp other_events do
    {by_event, []} = Plugs.parse(read("designed_live_event_plugs.json"))
    others = Map.delete(by_event, @event)
    for {_event, worlds} <- others, {_world, rows} <- worlds, row <- rows, do: row.socket_id
  end

  defp raised?(%{flags: flags}), do: rem(flags, 2) == 1
  defp raised_rows, do: Enum.filter(rows(), &raised?/1)

  defp row!(socket),
    do: Enum.find(rows(), &(&1.socket_id == socket)) || flunk("no row for #{socket}")

  defp saved(world, place), do: %{world_id: world, zone_id: 1, position: place, rotation: @deg0}
  defp login(saved), do: elem(Instances.login_spawn(%{id: 1, name: "One"}, saved), 0).position
  defp arrive(saved), do: elem(Instances.destination(%{}, saved), 1).position

  test "the districts that come with their own ground are the ones looked at here" do
    assert Enum.sort(for row <- raised_rows(), do: row.socket_id) == Enum.sort(Map.keys(@raised))
  end

  # Every place that is no place to stand while the plug is there, and why.
  defp lost do
    for(
      {socket, %{under: places}} <- @raised,
      {place, m} <- places,
      do: {socket, place, "#{m} m under its ground"}
    ) ++
      for {socket, places} <- @filled, place <- places, do: {socket, place, "in a prop"}
  end

  test "who logged out where the plug leaves no room comes in at a free place while it is there, and at its own after" do
    assert Enum.sort(Enum.uniq(for {socket, _, _} <- lost(), do: socket)) ==
             Enum.sort(for row <- rows(), do: row.socket_id)

    for {socket, place, why} <- lost() do
      %{world_id: world} = row!(socket)
      saved = saved(world, place)
      :ok = LiveEvents.override(@event, :on)
      free = login(saved)

      assert free != place,
             "#{socket}: a login at #{inspect(place)} comes in #{why}"

      assert arrive(saved) == free
      assert SafeSpots.find(LiveEvents.plugs(world), free) == nil

      :ok = LiveEvents.override(@event, :off)
      assert {login(saved), arrive(saved)} == {place, place}
    end
  end

  # Every place of the decoration that has no floor under it once it is gone: the raised ground, and props.
  defp gone do
    for({socket, %{over: places}} <- @raised, {place, _} <- places, do: {socket, place}) ++
      for {socket, places} <- @on_props, place <- places, do: {socket, place}
  end

  test "who logged out on the raised ground or on a prop comes in where it stood while the event is on, and on the city's floor after it" do
    assert Enum.sort(Enum.uniq(for {socket, _} <- gone(), do: socket)) ==
             Enum.sort(for row <- rows(), do: row.socket_id)

    for {socket, {x, y, z} = place} <- gone() do
      saved = saved(row!(socket).world_id, place)
      :ok = LiveEvents.override(@event, :on)
      assert {login(saved), arrive(saved)} == {place, place}, "#{socket}, event on"

      :ok = LiveEvents.override(@event, :off)
      {fx, fy, fz} = floor = login(saved)
      assert arrive(saved) == floor
      assert floor != place, "#{socket}: a login at #{inspect(place)} hangs in the air"
      assert fy < y - 1.5, "#{socket}: #{inspect(place)} leads to #{inspect(floor)}"
      assert :math.sqrt((fx - x) ** 2 + (fz - z) ** 2) < 10
      # That floor is the city's own: nobody is moved off it.
      assert {login(%{saved | position: floor}), arrive(%{saved | position: floor})} ==
               {floor, floor}
    end
  end

  # A unit stands on a floor the client has. So where one is, or a place of the plain city from the lists above, nobody
  # may be moved while there is no decoration, which is most of the year.
  test "without the decoration nobody is moved who stands where the plain city has a floor" do
    :ok = LiveEvents.override(@event, :off)

    for world <- rows() |> Enum.map(& &1.world_id) |> Enum.uniq() do
      down = LiveEvents.plugs_down(world)
      assert down != []
      units = city(world)
      assert length(units) > 500

      moved =
        for {creature, place} <- units,
            SafeSpots.after_plugs(down, place) != nil,
            do: {creature, to_10cm(place)}

      assert Enum.sort(moved) == if(world == 51, do: @of_the_festival, else: []), "#{world}"
    end

    for {socket, place, _why} <- lost(),
        do: assert(login(saved(row!(socket).world_id, place)) == place)
  end

  # They stay after the event for a player with a finished quest (docs/design/live-events.md, "After the end"), while the
  # decoration goes: on a place that only a plug makes, one would hang in the air, and who came to it would be taken away.
  test "who takes in a quest after the event stands on the city's floor" do
    :ok = LiveEvents.override(@event, :off)

    for world <- rows() |> Enum.map(& &1.world_id) |> Enum.uniq() do
      down = LiveEvents.plugs_down(world)
      staying = LiveEventHooks.hand_in_defs(world)
      assert staying != []

      for %{creature_id: creature, position: [x, y, z]} <- staying,
          do:
            assert(
              SafeSpots.after_plugs(down, {x, y, z}) == nil,
              "#{world}: #{creature} at #{inspect({x, y, z})} stands on the decoration"
            )
    end
  end

  test "who stands there when the event begins is taken off before the ground comes; who stands on it when it ends is taken to the city's" do
    world = 980_000 + System.unique_integer([:positive])

    rows = for row <- rows(), do: %{row | world_id: world}

    put_rows(
      %{@event => rows},
      read("designed_live_event_safe_spots.json"),
      read("designed_live_event_after_spots.json")
    )

    zone = start_zone(world_id: world)

    under = for {_socket, place, _why} <- lost(), do: place
    over = for {_socket, place} <- gone(), do: place

    for {place, i} <- Enum.with_index(under ++ over),
        do: enter(zone, client(place), id: 7_800 + i, position: place)

    :ok = LiveEvents.override(@event, :on)

    for place <- under do
      assert_receive {:moved, ^place, %{world_id: ^world, world_change: true, position: free},
                      before},
                     3_000,
                     "#{inspect(place)} is left where the plug leaves no room"

      assert free != place
      assert before == [], "#{inspect(place)}: the ground came before the move"
    end

    # The ones on top have the plugs, so their places were looked at too.
    for place <- over do
      assert_receive {:plugs, ^place, [_ | _]}, 3_000
      refute_received {:moved, ^place, _, _}
    end

    :ok = LiveEvents.override(@event, :off)

    down = LiveEvents.plugs_down(world)
    assert length(down) == length(rows)

    for place <- over do
      assert_receive {:gone, ^place}, 3_000

      assert_receive {:moved, ^place, %{world_id: ^world, world_change: true, position: spot}, _},
                     3_000,
                     "#{inspect(place)} is left in the air"

      assert spot == SafeSpots.after_plugs(down, place)
    end
  end

  # Places of the plain city in the raised districts that its terrain says nothing of: a stair, the roof of a building and a paved
  # floor (a landing pad) of each. The decoration leaves them as they are, so they are there before, during and after it.
  @of_the_city %{
    2293 => [
      stair: {-3458.99, -884.94, -1004.98},
      roof: {-3544.49, -864.9, -967.98},
      floor: {-3482.99, -869.18, -911.98}
    ],
    2296 => [
      stair: {-3734.99, -869.43, -688.48},
      roof: {-3752.99, -856.91, -752.98},
      floor: {-3632.99, -861.29, -792.98}
    ],
    2298 => [
      stair: {-3338.99, -895.06, -716.48},
      roof: {-3316.99, -904.34, -627.98},
      floor: {-3380.99, -882.15, -653.48}
    ]
  }

  test "who stands on a stair, a roof or a paved floor of the city there as the ground goes is not touched" do
    assert Enum.sort(Map.keys(@of_the_city)) == Enum.sort(Map.keys(@raised))

    for {socket, places} <- @of_the_city, {what, place} <- places do
      assert Plugs.on?(row!(socket), place)
      :ok = LiveEvents.override(@event, :on)

      # In a cast, on a mount, with a buff, as the zone keeps them.
      held =
        %{
          connection: self(),
          mount: %{guid: 8},
          auras: %{1 => %{spell4_id: 34_801}},
          caster: %{casts: [1]}
        }
        |> state(1000, 22)
        |> put_in([:entities, 7, Access.key!(:position)], place)
        |> LiveEventPlugs.sync()

      assert held.player_info[7].live_plugs != []
      :ok = LiveEvents.override(@event, :off)
      gone = held |> LiveEventPlugs.sync() |> LiveEventPlugs.sync()
      assert gone.player_info[7].live_plugs == []

      refute_received {:teleport_to, _},
                      "#{socket}: moved off a #{what} of the city, #{inspect(place)}"

      kept = &Map.drop(&1.player_info[7], [:live_plugs, :fall_exempt_until])
      assert kept.(gone) == kept.(held), "#{socket}: #{what}"
      assert gone.entities == held.entities

      saved = saved(22, place)
      assert {login(saved), arrive(saved)} == {place, place}, "#{socket}: #{what}"
    end
  end

  # Over the deepest raise (18.7 m): a fall that costs a player at full health 60 %.
  @high {1.0, 40.0, 1.0}

  test "the ground goes from under a player with the event: that fall costs nothing, on foot or mounted, however little health it has" do
    world = 980_000 + System.unique_integer([:positive])

    for {flags, free?} <- [{63, true}, {62, false}],
        info <- [%{}, %{mount: %{}}],
        health <- [1000, 1] do
      row = %{
        world_id: world,
        socket_id: 1976,
        plug_id: 3245,
        flags: flags,
        area: {0, 0, 64, 64},
        units: []
      }

      put_rows(%{@event => [row]})
      :ok = LiveEvents.override(@event, :on)
      held = info |> state(health, world) |> LiveEventPlugs.sync()
      assert held.player_info[7].live_plugs == [row]

      # While the ground is there a fall costs what it costs, and can kill.
      assert fallen(held, @high, 0.0) in 1..health

      :ok = LiveEvents.override(@event, :off)
      without = LiveEventPlugs.sync(held)
      assert without.player_info[7].live_plugs == []
      taken = fallen(without, @high, 0.0)

      if free?,
        do: assert(taken == 0, "the fall cost #{taken} of #{health}, #{inspect(Map.keys(info))}"),
        # A plug that left the city's ground as it is took none away.
        else: assert(taken in 1..health)
    end
  end

  test "only who is in a raised district when the ground goes falls free: elsewhere in the city a fall a second later costs health" do
    world = 980_000 + System.unique_integer([:positive])

    row = %{
      world_id: world,
      socket_id: 1976,
      plug_id: 3245,
      flags: 63,
      area: {0, 0, 64, 64},
      units: []
    }

    flat = %{row | socket_id: 1970, flags: 62, area: {100, 0, 164, 64}}
    put_rows(%{@event => [row, flat]})

    for {{x, z}, free?} <- [
          {{1.0, 1.0}, true},
          {{-9.0, 1.0}, false},
          {{1.0, 90.0}, false},
          {{110.0, 1.0}, false}
        ] do
      at = {x, 20.0, z}
      :ok = LiveEvents.override(@event, :on)

      held =
        %{}
        |> state(1000, world)
        |> put_in([:entities, 7, Access.key!(:position)], at)
        |> LiveEventPlugs.sync()

      assert [_, _] = held.player_info[7].live_plugs
      :ok = LiveEvents.override(@event, :off)
      taken = held |> LiveEventPlugs.sync() |> fallen(at, 0.0, 1_000)

      if free?,
        do: assert(taken == 0, "the fall in the district cost #{taken}"),
        else: assert(taken in 1..999, "a fall at #{inspect(at)} after the event cost nothing")
    end
  end

  # Who comes in up there after the event all the same (a GM's teleport, a row taken out of the file) has no grace: the first
  # 15 m are free, then it is 2.5 % of the health a metre (`BezgelorCore.Fall`). Every place here that a player walks to is
  # lower than that.
  test "the fall of who logged out on the raised ground and comes in after the event takes no health" do
    for {socket, %{over: places}} <- @raised,
        {{x, y, z}, metres} <- places,
        info <- [%{}, %{mount: %{}}],
        health <- [1000, 1] do
      %{world_id: world} = row!(socket)
      ground = y - metres
      player = state(info, health, world)

      assert fallen(player, {x, y, z}, ground) == 0,
             "#{socket}: #{metres} m from #{inspect({x, y, z})}"

      # The same fall from higher up does: it is found, and it is the height that makes it free.
      higher = ground + Fall.safe_drop() + 5.0

      assert fallen(player, {x, higher, z}, ground) in 1..health,
             "#{socket}: a longer fall there was not found"
    end
  end

  test "no unit of the city or of the event is lost under the ground or the props, and somebody can stand beside each" do
    :ok = LiveEvents.override(@event, :on)
    assert rows() != []
    units = rows() |> Enum.map(& &1.world_id) |> Enum.uniq() |> Map.new(&{&1, units(&1)})

    for %{world_id: world, socket_id: socket, area: {x0, z0, x1, z1}} = row <- rows() do
      near =
        for {_id, {x, _, z}} = unit <- units[world], x >= x0, x < x1, z >= z0, z < z1, do: unit

      assert length(near) >= 20, "#{socket}: its units are not there"

      left =
        for {id, place} <- near, SafeSpots.find([row], place) != nil, do: {id, to_10cm(place)}

      assert Enum.sort(left) == Enum.sort(Map.get(@among_the_props, socket, [])), "#{socket}"

      # A player talks to a unit, uses or attacks it from within 5 m: two cells of 2 m.
      shut =
        for {id, {x, y, z} = place} <- near,
            {id, to_10cm(place)} not in @out_of_reach,
            Enum.all?(
              for(dx <- [-3, -1, 1, 3], dz <- [-3, -1, 1, 3], do: {x + dx, y, z + dz}),
              &SafeSpots.find([row], &1)
            ),
            do: {id, place}

      assert shut == [], "#{socket}: nobody can stand beside #{inspect(shut)}"
    end
  end

  # Districts that are not decorated yet, each with walkable places of the city that its plug would fill or shut in.
  @bare %{
    1967 => [{3929.0, -840.5, -1785.0}],
    1969 => [{4279.0, -793.8, -1815.0}],
    1970 => [{3851.0, -858.7, -1621.0}],
    1971 => [{4087.0, -820.7, -1585.0}],
    1978 => [{4131.0, -806.6, -2267.0}],
    2286 => [{-2795.0, -921.7, -1387.0}],
    2287 => [{-2935.0, -907.6, -1327.0}],
    2288 => [{-3103.0, -891.9, -1207.0}],
    2289 => [{-3293.0, -896.0, -1183.0}],
    2290 => [{-2951.0, -896.3, -1125.0}],
    2292 => [{-3121.0, -896.5, -945.0}],
    2295 => [{-2921.0, -905.3, -887.0}],
    2300 => [{-3037.0, -905.9, -679.0}],
    2301 => [{-2851.0, -881.0, -683.0}]
  }

  # Units that stood aside for a plug that is not shown: each stands where its own row has it.
  @back [
    {51, 72_197, {4188.8, -799.2, -1934.5}},
    {51, 72_234, {4179.8, -800.5, -1915.6}},
    {22, 70_903, {-2873.3, -896.6, -755.7}}
  ]

  test "a district that is not decorated yet: no plug, no list, nobody moved, and its units in their places" do
    decorated = Enum.sort(for row <- rows(), do: row.socket_id)
    assert decorated == [1968, 2293, 2296, 2298]
    lists = read("designed_live_event_safe_spots.json")

    assert Enum.sort(for {socket, _} <- lists["sockets"], do: String.to_integer(socket)) ==
             Enum.sort(decorated ++ other_events())

    :ok = LiveEvents.override(@event, :on)
    shown = for world <- [22, 51], %{socket_id: socket} <- LiveEvents.plugs(world), do: socket
    assert Enum.sort(shown) == decorated

    for {socket, places} <- @bare, place <- places do
      saved = saved(if(socket < 2000, do: 51, else: 22), place)
      assert {login(saved), arrive(saved)} == {place, place}, "#{socket}"
    end

    for {world, creature, place} <- @back do
      there = for d <- LiveEvents.spawn_defs(world), d.creature_id == creature, do: d.position
      assert place in Enum.map(there, &to_10cm(place(&1))), "#{creature}: #{inspect(there)}"
    end

    # Somebody who stands there as the event begins is not moved either.
    world = 980_000 + System.unique_integer([:positive])
    put_rows(%{@event => for(row <- rows(), do: %{row | world_id: world})}, lists)
    zone = start_zone(world_id: world)
    places = for {_socket, places} <- @bare, place <- places, do: place

    for {place, i} <- Enum.with_index(places),
        do: enter(zone, client(place), id: 7_900 + i, position: place)

    :ok = LiveEvents.override(@event, :on)

    for place <- places do
      # The plugs of the districts next to it have come, so its place was looked at.
      assert_receive {:plugs, ^place, [_ | _]}, 3_000
      refute_received {:moved, ^place, _, _}
    end
  end

  defp to_10cm(place),
    do: place |> Tuple.to_list() |> Enum.map(&Float.round(&1 / 1, 1)) |> List.to_tuple()

  # The object spawns a zone puts up (`Zone.Creatures`): resources, collectables, mailboxes, bind points, portals.
  @objects [5, 8, 12, 14, 19]

  # Every unit of a world where its zone puts it: the captured ones with their moves, ours, and the event's.
  defp units(world) do
    event = LiveEvents.spawn_defs(world)
    assert event != []
    city(world) ++ for unit <- event, do: {unit.creature_id, place(unit.position)}
  end

  # The same without the event's.
  defp city(world) do
    {:ok, data} = Store.get_creature_spawns(world)
    captured = DesignedSpawns.apply_moves(data.creature_spawns, world)
    objects = for o <- Map.get(data, :object_spawns, []), o[:entity_type] in @objects, do: o
    assert captured != []

    for unit <- captured ++ objects ++ DesignedSpawns.for_world(world),
        do: {unit.creature_id, place(unit.position)}
  end

  defp place([x, y, z]), do: {x, y, z}
  defp place({_, _, _} = place), do: place

  # A zone with one player on foot or mounted (`info`), as far as the plugs and the falls read it.
  defp state(info, health, world) do
    player = %Entity{guid: 7, type: :player, position: @high, health: health, max_health: 1000}
    connection = spawn(fn -> Process.sleep(:infinity) end)

    %{
      instance_id: 1,
      zone_id: world,
      entities: %{7 => player},
      player_info: %{7 => Map.merge(%{connection: connection, character: %{}}, info)}
    }
  end

  # What a free fall from the place onto flat ground takes of the health: 10 m in the first second, a position
  # every 100 ms.
  defp fallen(state, {x, y, z}, ground, later \\ 0) do
    now = System.monotonic_time(:millisecond) + later
    steps = Stream.map(0..1_000, &max(y - 0.1 * &1 * &1, ground))
    down = Enum.take_while(steps, &(&1 > ground)) ++ [ground]

    after_it =
      down
      |> Enum.with_index()
      |> Enum.reduce(state, fn {height, i}, state ->
        FallDamage.moved(state, 7, {x, height, z}, now + i * 100, fn _, _ -> ground end)
      end)

    state.entities[7].health - after_it.entities[7].health
  end

  # A player's connection, named by the place it stands on: its move with the plugs it had been sent before, its
  # plugs, and their going. The client's parser does not read these packets (`connection/1` hands it every one, and
  # two dozen players who see each other keep it busy for longer than the test waits): other tests ask it.
  defp client(place) do
    test = self()

    spawn_link(fn ->
      loop = fn loop, had ->
        receive do
          {:"$gen_cast", {:send_packet, op, data}} ->
            case plugs([{op, data}], for({:up, guid, _} <- had, do: guid)) do
              [{:up, _, _} = up] ->
                send(test, {:plugs, place, [up]})
                loop.(loop, [up | had])

              [{:down, _}] ->
                send(test, {:gone, place})
                loop.(loop, had)

              [] ->
                loop.(loop, had)
            end

          {:teleport_to, location} ->
            send(test, {:moved, place, location, had})
            loop.(loop, had)

          _ ->
            loop.(loop, had)
        end
      end

      loop.(loop, [])
    end)
  end
end
