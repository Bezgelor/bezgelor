defmodule BezgelorWorld.Scripts.GuardiansOfTheGrove.Plan do
  @moduledoc """
  The places, the waves and the scale of Guardians of the Grove (`Scripts.GuardiansOfTheGrove`). Pure.

  From the client's tables (reference): the event's objectives and their timers, the creatures, the tree's centre (WorldLocation2 43383), the
  four quadrants' centres (45436 to 45439), the sixteen seeds (objective 2582 counts 16), the three rounds and the lines. Everything else here
  is designed: where in its quadrant a seed or a primal stands, the way the Strain and the constructs walk, what a wave is made of, when it
  comes and how many come for a group of a given size (docs/design/designed-values.md, "Guardians of the Grove").
  """

  alias BezgelorData.Terrain
  alias BezgelorWorld.CreatureProperties

  @world 1061
  @centre {3604.0, -927.2, -5649.5}
  @radius 200.0

  # -- creatures (Creature2) ---------------------------------------------------------------------

  @seed 54_790
  @primal 55_056
  @anti_primal 56_252
  @caretaker 56_122
  @sproutlings %{offensive: 54_793, defensive: 54_819, special: 54_820}
  @constructs %{defender: 54_806, protector: 54_807}

  # `prey`: what a kind goes for. The client's factions say it: 1267 (striker, shambler, chomper, buzzer, jelly, breaker) is at war with the
  # grove's sproutlings and primals too, 1265 and 1268 (sniper, redeemer, hero-killer, defiler) with players alone. That the
  # "Primal-Striker" is the one that runs for the primals first is its name (designed).
  @strain %{
    striker: %{id: 54_795, prey: :primals},
    shambler: %{id: 54_797, prey: :sproutlings},
    chomper: %{id: 54_798, prey: :sproutlings},
    buzzer: %{id: 54_799, prey: :sproutlings},
    jelly: %{id: 54_805, prey: :sproutlings},
    breaker: %{id: 54_803, prey: :sproutlings},
    sniper: %{id: 54_800, prey: :players},
    redeemer: %{id: 54_801, prey: :players},
    hero_killer: %{id: 54_802, prey: :players},
    defiler: %{id: 54_804, prey: :players}
  }

  def world, do: @world
  def centre, do: @centre
  def radius, do: @radius
  def seed, do: @seed
  def primal, do: @primal
  def anti_primal, do: @anti_primal
  def caretaker, do: @caretaker
  def sproutling(form), do: Map.fetch!(@sproutlings, form)
  def construct(kind), do: Map.fetch!(@constructs, kind)
  def strain(kind), do: Map.fetch!(@strain, kind).id
  def prey(kind), do: Map.fetch!(@strain, kind).prey
  def strain_kinds, do: Map.keys(@strain)

  @foes [@anti_primal | Enum.map(@strain, fn {_kind, %{id: id}} -> id end)]

  @doc "The creatures the players fight: the Strain's ten kinds and the Anti-Primal."
  def foes, do: @foes

  @level 50
  @run_speed 7.0
  @assault_rating 35
  @move_speed 100

  @doc "The level every unit of the battle has (their Creature2 rows' only one)."
  def level, do: @level

  @doc "A creature's pace (m/s): its own move-speed property (Creature2OverrideProperties) of the 7 m/s of a run (designed)."
  def speed(creature_id),
    do: @run_speed * (CreatureProperties.own_value(creature_id, @move_speed) || 1.0)

  @blow_share 0.75

  @doc "What a creature's blows take off another creature in one turn of the battle: three quarters of its AssaultRating (designed)."
  def blow(creature_id),
    do: round(CreatureProperties.property(creature_id, @level, @assault_rating) * @blow_share)

  # -- places ------------------------------------------------------------------------------------

  @quadrants [:green, :blue, :yellow, :red]

  # The flat floor of each quadrant round its centre. `seeds` 14 m and `primals` 6 m from the centre at these angles (degrees from +x to +z):
  # the client's map leaves no prop or slope there; the stairs to the tree and the bank on the other side are kept free.
  @places %{
    green: %{
      centre: {3493.7, -966.6, -5755.6},
      bearing: 224,
      seeds: [120, 150, 300, 330],
      primals: [135, 180, 285, 330]
    },
    blue: %{
      centre: {3710.0, -966.6, -5756.7},
      bearing: 315,
      seeds: [30, 60, 195, 225],
      primals: [45, 90, 150, 225]
    },
    yellow: %{
      centre: {3487.7, -966.6, -5537.8},
      bearing: 136,
      seeds: [30, 60, 210, 240],
      primals: [45, 135, 225, 315]
    },
    red: %{
      centre: {3707.6, -966.6, -5539.2},
      bearing: 47,
      seeds: [120, 150, 300, 330],
      primals: [90, 165, 285, 345]
    }
  }

  @seed_ring 14.0
  @primal_ring 6.0

  @doc "The four quadrants, in the order of the client's health bars (2639 to 2642)."
  def quadrants, do: @quadrants

  def quadrant_centre(quadrant), do: @places[quadrant].centre

  @doc "The sixteen seed places: `[{{quadrant, 1..4}, position}]`."
  def seeds, do: ring(:seeds, @seed_ring)

  @doc "The sixteen primal places: `[{{quadrant, 1..4}, position}]`."
  def primals, do: ring(:primals, @primal_ring)

  def seed_place(slot), do: seeds() |> List.keyfind!(slot, 0) |> elem(1)

  defp ring(what, radius) do
    for quadrant <- @quadrants, {angle, i} <- Enum.with_index(@places[quadrant][what], 1) do
      {cx, y, cz} = quadrant_centre(quadrant)
      {{quadrant, i}, around({cx, y, cz}, radius, angle)}
    end
  end

  # The Strain comes from outside the grove ("The Strain will emerge from grimworms outside the grove", 569309) along its outer walk, a level
  # ring round the tree that all four quadrants lie on: half of them from each side, from 36 degrees off, 95 m. The way keeps clear of the
  # crystals out there and, near the quadrant, of the pillars round it.
  @walk_radius 151.0
  @walk_radius_near 157.0
  @walk_height -966.0

  @doc """
  The way of the `i`th unit of a wave (from 0) to its quadrant: the point it comes in at and those it runs through, the last beside the
  quadrant's centre. Even ones come from one side, odd ones from the other, in three files.
  """
  @spec approach(atom(), non_neg_integer()) :: [{float(), float(), float()}, ...]
  def approach(quadrant, i) do
    side = if rem(i, 2) == 0, do: 1, else: -1
    file = (rem(div(i, 2), 3) - 1) * 1.5
    behind = div(i, 6) * 2

    for off <- [36 + behind, 30, 24, 18, 12, 6] do
      radius = if off > 12, do: @walk_radius, else: @walk_radius_near
      {x, _, z} = around(@centre, radius + file, @places[quadrant].bearing + side * off)
      {x, ground(x, z, @walk_height), z}
    end
  end

  # The constructs come down from the tree ("Eldan constructs will appear at the tree and make their way through the grove", 569310): the
  # stairs of the grove's north or south side, across the middle tier, then the quadrant's own stairs. The heights are the stairs'.
  @north [{3604.0, -935.6, -5693.5}, {3604.0, -936.3, -5700.0}, {3604.0, -951.1, -5734.0}]
  @south [
    {3604.0, -935.6, -5605.5},
    {3604.0, -935.7, -5599.0},
    {3604.0, -951.1, -5565.0},
    {3604.0, -951.1, -5556.0}
  ]
  @paths %{
    green:
      @north ++
        [
          {3582.5, -950.3, -5732.1},
          {3563.0, -949.8, -5730.2},
          {3543.5, -951.1, -5728.4},
          {3522.5, -951.1, -5727.9},
          {3496.9, -966.6, -5752.5}
        ],
    blue:
      @north ++
        [
          {3624.2, -950.4, -5731.9},
          {3642.5, -949.7, -5729.8},
          {3669.9, -951.1, -5726.6},
          {3679.5, -951.1, -5725.8},
          {3704.4, -966.6, -5751.0}
        ],
    yellow:
      @south ++
        [
          {3586.2, -951.0, -5556.4},
          {3560.0, -950.1, -5557.0},
          {3541.2, -951.1, -5567.0},
          {3521.5, -951.1, -5570.3},
          {3495.0, -966.6, -5544.8}
        ],
    red:
      @south ++
        [
          {3618.8, -951.1, -5556.8},
          {3640.0, -950.1, -5558.0},
          {3661.0, -951.1, -5567.4},
          {3679.0, -951.1, -5570.0},
          {3704.5, -966.6, -5542.5}
        ]
  }

  @doc "The way of an Eldan construct from the tree to a quadrant: where it appears, then the points it walks through."
  def construct_path(quadrant), do: Map.fetch!(@paths, quadrant)

  @doc "The point `radius` m from `{x, y, z}` at `degrees` (from +x towards +z), at its height."
  def around({x, y, z}, radius, degrees) do
    a = degrees * :math.pi() / 180
    {x + radius * :math.cos(a), y, z + radius * :math.sin(a)}
  end

  # The terrain's height, or `y` where the server has no terrain files.
  defp ground(x, z, y) do
    case Terrain.height_at(@world, x, z) do
      h when is_number(h) and abs(h - y) <= 5.0 -> h * 1.0
      _ -> y
    end
  end

  # -- the rounds (PublicEventObjective) -----------------------------------------------------------

  # `defend`, `attack` and `rest` are the client's timers: 480 s, 600 s and 120 s.
  @rounds %{
    1 => %{defend: 2401, onslaught: 2590, primals: 2444, attack: 2402, anti: 2591, call: 529_709},
    2 => %{
      defend: 2404,
      onslaught: 2593,
      primals: 2538,
      attack: 2405,
      anti: 2594,
      call: 529_708,
      rest: 2403,
      seeds: 2592,
      build: 530_699
    },
    3 => %{
      defend: 2407,
      onslaught: 2596,
      primals: 2539,
      call: 529_704,
      rest: 2406,
      seeds: 2595,
      build: 530_651
    }
  }
  @first_health 2639

  def last_round, do: 3

  @doc "The objectives of round `n`, its call to defend and, after the first, its rest."
  def objectives(n), do: Map.fetch!(@rounds, n)

  @doc "The health bar of a quadrant in round `n`: 2639 to 2642 in the first, four on in each of the next two."
  def health_bar(n, quadrant),
    do: @first_health + 4 * (n - 1) + Enum.find_index(@quadrants, &(&1 == quadrant))

  # -- the waves -----------------------------------------------------------------------------------

  @waves_per_round 7
  @first_wave_ms 10_000
  @wave_ms 60_000

  # The most of a wave's units that come to one quadrant, a Grove-Breaker not counted.
  @most_units 8

  def waves_per_round, do: @waves_per_round
  def first_wave_ms, do: @first_wave_ms
  def wave_ms, do: @wave_ms

  # What each wave of a round is made of: its units take the kinds in turn. Designed: that the later rounds bring the harder kinds, and which.
  @waves %{
    1 => [
      [:striker],
      [:striker, :shambler],
      [:jelly, :buzzer],
      [:striker, :shambler, :breaker],
      [:shambler, :striker],
      [:striker, :buzzer, :jelly],
      [:striker, :shambler, :buzzer]
    ],
    2 => [
      [:striker, :chomper],
      [:sniper, :striker],
      [:shambler, :redeemer],
      [:chomper, :striker, :breaker],
      [:buzzer, :sniper],
      [:striker, :redeemer, :jelly],
      [:shambler, :chomper, :breaker]
    ],
    3 => [
      [:striker, :hero_killer],
      [:chomper, :defiler],
      [:striker, :sniper, :breaker],
      [:shambler, :hero_killer],
      [:redeemer, :striker, :sniper],
      [:defiler, :buzzer, :chomper],
      [:striker, :hero_killer, :breaker]
    ]
  }

  @doc """
  Wave `k` (from 1) of round `n` for `members` players: `[{quadrant, [kind]}]`, against the quadrants in `standing` (those that still have a
  primal), in that order. A Grove-Breaker comes with the first quadrant's alone.
  """
  @spec wave(pos_integer(), pos_integer(), non_neg_integer(), [atom()]) :: [{atom(), [atom()]}]
  def wave(n, k, members, standing) do
    kinds = @waves |> Map.fetch!(n) |> Enum.at(k - 1)
    common = kinds -- [:breaker]
    attacked = Enum.take(standing, quadrants_attacked(members))
    sizes = members |> units_in_wave() |> share_out(length(attacked))

    for {{quadrant, size}, i} <- attacked |> Enum.zip(sizes) |> Enum.with_index() do
      units = common |> Stream.cycle() |> Enum.take(min(size, @most_units))
      {quadrant, if(i == 0 and :breaker in kinds, do: units ++ [:breaker], else: units)}
    end
  end

  # -- the scale ----------------------------------------------------------------------------------

  # Small steps, and the units spread over the quadrants early: many on one quadrant kill its sproutlings before the players can turn to them
  # all, so a step that sends more to the same place makes the battle much harder for one more player.

  @doc "How many quadrants a wave comes against: one more for every four players, all four from 13."
  def quadrants_attacked(members), do: (members / 4) |> ceil() |> max(1) |> min(4)

  @doc "How many units a wave has in all, without its Grove-Breaker: one, and nine for every twenty players; two at least."
  def units_in_wave(members), do: max(1 + div(9 * members, 20), 2)

  # `total` over so many places, as evenly as it goes: the first ones get one more.
  defp share_out(_total, 0), do: []

  defp share_out(total, places),
    do: for(i <- 1..places, do: div(total, places) + if(i <= rem(total, places), do: 1, else: 0))

  @doc "A Grove-Breaker's health: its Creature2 row's (a creature for 20 players), by the share of them that is there, 15 % at least."
  def breaker_health(members) do
    share = (members / 20) |> max(0.15) |> min(1.0)
    round(CreatureProperties.max_health(strain(:breaker), @level) * share)
  end

  @doc "How many Anti-Primals stand in each quadrant after a lost round: four for every five players in all, one to sixteen."
  @spec anti_primals(non_neg_integer()) :: [{atom(), 0..4}]
  def anti_primals(members) do
    total = (4 * members / 5) |> ceil() |> max(1) |> min(16)
    Enum.zip(@quadrants, share_out(total, length(@quadrants)))
  end

  # -- the medal ----------------------------------------------------------------------------------

  # What winning is worth, against thresholds the surviving Special Sproutlings set ("the more that survive until the end, the greater the
  # medal", 569312). Nine for silver is a player's account; thirteen for gold is designed.
  @points 10
  @silver_specials 9
  @gold_specials 13

  def points, do: @points

  @doc "The bronze, silver and gold thresholds for a battle won with `specials` Special Sproutlings standing."
  def thresholds(specials) when specials >= @gold_specials, do: [3, 5, @points]
  def thresholds(specials) when specials >= @silver_specials, do: [5, @points, 2 * @points]
  def thresholds(_specials), do: [@points, 2 * @points, 3 * @points]

  # -- the client's lines (LocalizedText) -----------------------------------------------------------

  @fallen %{red: 527_425, yellow: 527_426, green: 527_427, blue: 527_428}
  @breaker_lines %{red: 527_417, yellow: 569_175, green: 569_179, blue: 569_183}
  @hero_killer_lines %{red: 527_421, yellow: 569_201, green: 569_205, blue: 569_209}

  @doc "\"A sproutling in the ... Quadrant has fallen!\""
  def fallen_line(quadrant), do: @fallen[quadrant]

  @doc "The four lines of a Grove-Breaker or a Hero-Killer on its way to `quadrant` (one is picked), none for another kind."
  def warning_lines(:breaker, quadrant), do: four(@breaker_lines[quadrant])
  def warning_lines(:hero_killer, quadrant), do: four(@hero_killer_lines[quadrant])
  def warning_lines(_kind, _quadrant), do: []

  defp four(first), do: Enum.to_list(first..(first + 3))
end
