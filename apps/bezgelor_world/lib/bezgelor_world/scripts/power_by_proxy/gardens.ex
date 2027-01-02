defmodule BezgelorWorld.Scripts.PowerByProxy.Gardens do
  @moduledoc """
  The three gardens of "Power by Proxy" and the celebration: the event's objectives

    * Carmine: 2234 "Meet Drusera", 2235 "Clear away rocks" (12 Garden Rocks 53897, thrown up by Propelling Pillar 60515);
    * Saffron: 2237, 2238 "Disperse bug swarms" (7 Bug Swarms 53369, blown away by Wind Blast 57489);
    * Teal: 2240, 2281 "Burn away the overgrowth" (30 Offensive Overgrowth 53914, near a player under Empowering Blaze
      78212);
    * 2236, 2239 and 2282 "Cast Voluminous Bloom in the center" (58706) of each, and its crop stands;
    * 2241 "Meet Drusera in the village square" (a talk, type 17) and 2290 "Celebrate"; from 2289 "Witness the Darkening
      Skies" on, the chapter is `Assaults`.

  The clearing objectives are kill counts (type 0): what a power takes dies, for the player whose power it was. The units
  stand from the start (the instance document) and nothing harms them before their step is open.

  Places, units, spells and lines are the client's, the pauses the recordings' to a second or two. The rest is ours and in
  docs/design/designed-values.md, "Power by Proxy".
  """

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.PowerByProxy
  alias BezgelorWorld.Scripts.PowerByProxy.Village

  import PowerByProxy, only: [advance: 1, advance: 2, line: 2, message: 2, open?: 2]

  @square 2241
  @celebrate 2290
  @dark_skies 2289

  # Drusera "Post Chasm - Escort AI version" in the gardens, "Invasion Helper Version" in the square from now on.
  @drusera 53_761
  @drusera_of_the_square 53_784

  # Garden Grow Bar, and its button "Voluminous Bloom".
  @bloom_gift 63_306
  @bloom 58_706

  @pillar 60_515
  # The Wind Blast's own cast at the swarms (it casts it by a Proxy row; TargetGroup 8086).
  @wind_blast_at_swarms 57_598
  # Empowering Blaze on the player and its Damage Aura.
  @blaze [78_212, 58_863]

  # The gardens in their order: the objectives, the middle (WorldLocation2 42404, 42419, 42443) and radius (42399, 42420,
  # 42442), Drusera's place (42445, 42444, 42446) and line, what is cleared, by which gift, and the crop with its places
  # (ours: two rings round the stone, as in the recordings).
  @gardens [
    carmine: %{
      meet: 2234,
      clear: 2235,
      bloom: 2236,
      middle: {-152.0, -879.11, 394.0},
      radius: 23.1,
      drusera: {{-164.69, -881.02, 378.35}, 1.651},
      line: 510_412,
      weeds: 53_897,
      count: 12,
      gift: 58_875,
      crop: 53_829,
      places: [
        {-152.0, -879.75, 401.0},
        {-146.5, -879.63, 398.4},
        {-145.2, -879.63, 392.4},
        {-149.0, -879.75, 387.7},
        {-155.0, -880.0, 387.7},
        {-158.8, -880.02, 392.4},
        {-157.5, -879.94, 398.4},
        {-150.3, -879.74, 405.9},
        {-143.7, -879.54, 402.6},
        {-140.2, -879.5, 396.1},
        {-141.2, -879.52, 388.7},
        {-146.4, -879.75, 383.4},
        {-153.7, -880.12, 382.1},
        {-160.3, -880.27, 385.4},
        {-163.8, -880.24, 391.9},
        {-162.8, -880.0, 399.3},
        {-157.6, -879.88, 404.6}
      ]
    },
    saffron: %{
      meet: 2237,
      clear: 2238,
      bloom: 2239,
      middle: {-331.2, -878.06, 390.9},
      radius: 20.3,
      drusera: {{-317.82, -879.57, 374.96}, -1.923},
      line: 510_413,
      weeds: 53_369,
      count: 7,
      gift: 58_895,
      crop: 53_862,
      places: [
        {-331.2, -879.79, 397.9},
        {-325.7, -879.85, 395.3},
        {-324.4, -879.75, 389.3},
        {-328.2, -879.75, 384.6},
        {-334.2, -879.75, 384.6},
        {-338.0, -879.62, 389.3},
        {-336.7, -879.75, 395.3},
        {-329.5, -879.7, 402.8},
        {-322.9, -879.75, 399.5},
        {-319.4, -879.75, 393.0},
        {-320.4, -879.75, 385.6},
        {-325.6, -879.75, 380.3},
        {-332.9, -879.75, 379.0},
        {-339.5, -879.62, 382.3},
        {-343.0, -879.62, 388.8},
        {-342.0, -879.62, 396.2},
        {-336.8, -879.75, 401.5}
      ]
    },
    teal: %{
      meet: 2240,
      clear: 2281,
      bloom: 2282,
      middle: {-243.1, -878.26, 247.3},
      radius: 22.5,
      drusera: {{-248.29, -879.4, 262.37}, 4.074},
      line: 510_414,
      weeds: 53_914,
      count: 30,
      gift: 59_227,
      crop: 53_861,
      places: [
        {-243.1, -879.38, 254.3},
        {-237.6, -879.38, 251.7},
        {-236.3, -879.38, 245.7},
        {-240.1, -879.25, 241.0},
        {-246.1, -879.26, 241.0},
        {-249.9, -879.38, 245.7},
        {-248.6, -879.38, 251.7},
        {-241.4, -879.38, 259.2},
        {-234.8, -879.38, 255.9},
        {-231.3, -879.33, 249.4},
        {-232.3, -879.38, 242.0},
        {-237.5, -879.38, 236.7},
        {-244.8, -879.38, 235.4},
        {-251.4, -879.38, 238.7},
        {-254.9, -879.38, 245.2},
        {-253.9, -879.37, 252.6},
        {-248.7, -879.38, 257.9}
      ]
    }
  ]

  # -- what is ours or read off a recording to a second or two, in one place ------------------------------

  # She is gone from the Elder's side when her line is over, and from a garden soon after its crop stands.
  @leaves_ms %{carmine: 9_000, saffron: 3_000, teal: 3_000}
  @near_her_m 12.0
  @line_ms 500

  # From the cast to the end of what it took: a rock is thrown up by the pillar's proxy at 1.5 s and breaks 2 s later
  # (58857), a swarm is gone 0.5 s after the blast (57598), a plant burns for 2 s (59261).
  @rock_ms 3_500
  @swarm_ms 500
  @plant_ms 2_000
  # The Blaze's reach (telegraph 8833).
  @blaze_m 5.0
  # So hard a blow that nothing survives it.
  @blow 10

  # How near the middle a player blooms a garden (the stone's top), and how long until the crop stands.
  @on_the_stone_m 5.0
  @bloom_ms 4_500

  # The celebration: Drusera's three lines and its end; dancers and fireworks.
  @celebration [{511_586, 0}, {511_600, 6_000}, {511_608, 12_000}]
  @celebration_ms 18_000
  @firework 59_715
  @firework_ms 3_000
  @fireworks [
    {-227.5, -878.97, 358.7},
    {-227.5, -878.88, 327.6},
    {-258.6, -879.0, 327.6},
    {-258.6, -879.12, 358.7}
  ]
  # Steamgliders "Dance Only" and dancing frizlets, in turn round the middle.
  @dancers [59_713, 59_714]
  @dance_floor [
    {-243.1, -878.24, 352.1},
    {-235.3, -878.24, 347.6},
    {-235.3, -878.24, 338.6},
    {-243.1, -878.24, 334.1},
    {-250.9, -878.24, 338.6},
    {-250.9, -878.24, 347.6}
  ]

  # -- lines (LocalizedText) and communicator messages ------------------------------------------------------

  # The Carmine Garden is clear: step on the stone. All gardens bloom: come back to the square (two).
  @step_on_the_stone 6696
  @back_to_the_square [{6697, 1_000}, {6698, 6_000}]
  # "No! This can't be happening! He's found us!"
  @found_us 511_655

  def drusera_of_the_square, do: @drusera_of_the_square
  def gardens, do: @gardens
  def spells, do: [@pillar, @wind_blast_at_swarms, @bloom]
  def gifts, do: [@bloom_gift | for({_, g} <- @gardens, do: g.gift)]
  def bloom_gift, do: @bloom_gift
  def dance_floor, do: @dance_floor

  @doc """
  `clearing`: units a power has taken that are still to go. `cleared`: how many each clearing objective counts.
  `blooming`: gardens a Bloom was cast in.
  """
  def new, do: %{clearing: MapSet.new(), cleared: %{}, blooming: MapSet.new()}

  @doc "What is to be cleared stands unharmed until its step, and its end is no kill to loot."
  def load do
    for {_, g} <- @gardens do
      flags = %{invulnerable: true, passive: true, stationary: true, no_loot: true}
      {:set_flags, {:creature_id, g.weeds}, flags}
    end
  end

  @doc "The gift whose bar the open step needs, or nil."
  def wanted(state) do
    Enum.find_value(@gardens, fn {_, g} ->
      cond do
        open?(state, g.clear) -> g.gift
        open?(state, g.bloom) -> @bloom_gift
        true -> nil
      end
    end)
  end

  # -- the steps -----------------------------------------------------------------------------------------------

  @doc "A step of the event opened, counted or closed: `{actions, state}`."
  def step(id, status, count, state)

  for {name, g} <- @gardens do
    def step(unquote(g.meet), :active, 0, state),
      do: {[{:timer, {:gardens, {:waits_in, unquote(name)}}, @leaves_ms[unquote(name)]}], state}

    def step(unquote(g.clear), :active, 0, state) do
      {here, state} = stand(unquote(name), state)

      {here ++ [line(unquote(g.line), @line_ms), harmable({:creature_id, unquote(g.weeds)})],
       state}
    end
  end

  for {_, g} <- @gardens do
    def step(unquote(g.clear), :active, count, state),
      do:
        {[], gardens(state, %{cleared: Map.put(state.gardens.cleared, unquote(g.clear), count)})}
  end

  def step(2236, :active, 0, state), do: {[message(@step_on_the_stone, 1_000)], state}

  def step(@square, :active, 0, state) do
    {here, state} = in_the_square(state)
    messages = for {id, ms} <- @back_to_the_square, do: message(id, ms)

    dancers =
      for {{x, _, z} = at, n} <- Enum.with_index(@dance_floor) do
        {mx, _, mz} = Village.centre()
        yaw = :math.atan2(x - mx, z - mz)
        {:spawn, Enum.at(@dancers, rem(n, 2)), at, yaw: yaw, level: 45, tag: :dancers}
      end

    peaceful = {:set_flags, {:spawned, :dancers}, %{invulnerable: true, passive: true}}
    {here ++ messages ++ dancers ++ [peaceful], state}
  end

  def step(@celebrate, :active, 0, state) do
    lines = for {text, ms} <- @celebration, do: line(text, ms)

    {lines ++
       [{:timer, {:gardens, :fireworks}, 500}, {:timer, {:advance, @celebrate}, @celebration_ms}],
     state}
  end

  def step(@dark_skies, :active, 0, state) do
    {here, state} = in_the_square(state)
    {here ++ [{:despawn, {:spawned, :fireworks}}, line(@found_us, 1_000)], state}
  end

  def step(_id, _status, _count, state), do: {[], state}

  defp stand(name, state) do
    {position, yaw} = @gardens[name].drusera
    Village.stand(state, name, position, yaw, @drusera)
  end

  defp in_the_square(state) do
    {position, yaw} = Village.drusera_place()
    Village.stand(state, :village_square, position, yaw, @drusera_of_the_square)
  end

  defp harmable(who), do: {:set_flags, who, %{invulnerable: false}}

  # -- twice a second --------------------------------------------------------------------------------------------

  @doc "She is met by who comes near her or into the garden; plants near a player in flames burn."
  def check(players, state, ctx) do
    Enum.reduce(@gardens, {[], state}, fn {_, g}, {actions, state} ->
      {more, state} =
        cond do
          open?(state, g.meet) -> {meet(players, g), state}
          open?(state, g.clear) -> clear(players, g, state, ctx)
          true -> {[], state}
        end

      {actions ++ more, state}
    end)
  end

  defp meet(players, %{meet: id, middle: middle, radius: radius, drusera: {her, _}}) do
    if Enum.any?(
         players,
         &(flat(&1.position, middle) <= radius or flat(&1.position, her) <= @near_her_m)
       ),
       do: [advance(id)],
       else: []
  end

  # A garden that has nothing left to clear is clear, whatever became of its last units.
  defp clear(players, g, state, ctx) do
    weeds = Context.creatures(ctx, g.weeds)

    cond do
      weeds == [] ->
        {[advance(g.clear, g.count - Map.get(state.gardens.cleared, g.clear, 0))], state}

      g.weeds == 53_914 ->
        burn(players, weeds, state, ctx)

      true ->
        {[], state}
    end
  end

  defp burn(players, plants, state, ctx) do
    blazing =
      Enum.filter(players, fn p -> Enum.any?(@blaze, &Context.has_aura?(ctx, p.guid, &1)) end)

    Enum.reduce(blazing, {[], state}, fn player, {actions, state} ->
      near = for p <- plants, flat(p.position, player.position) <= @blaze_m, do: p.guid
      {more, state} = take(near, player.guid, @plant_ms, state)
      {actions ++ more, state}
    end)
  end

  # -- the player's powers ------------------------------------------------------------------------------------------

  @doc "A power of the gardens was cast (`PowerByProxy.on_signal/3`)."
  def cast(%{spell: @bloom, player: guid}, state, ctx) do
    with {name, g} <- Enum.find(@gardens, fn {_, g} -> open?(state, g.bloom) end),
         false <- MapSet.member?(state.gardens.blooming, name),
         %{position: at} <- Context.player(ctx, guid),
         true <- flat(at, g.middle) <= @on_the_stone_m do
      {[{:timer, {:gardens, {:blooms, name}}, @bloom_ms}],
       gardens(state, %{blooming: MapSet.put(state.gardens.blooming, name)})}
    else
      _ -> :ok
    end
  end

  def cast(%{spell: spell, player: guid, targets: targets}, state, ctx) do
    {creature, ms} = if spell == @pillar, do: {53_897, @rock_ms}, else: {53_369, @swarm_ms}
    {_, g} = Enum.find(@gardens, fn {_, g} -> g.weeds == creature end)

    if open?(state, g.clear) do
      found =
        Enum.filter(
          targets,
          &match?(%{creature_id: ^creature, alive?: true}, Context.creature(ctx, &1))
        )

      take(found, guid, ms, state)
    else
      :ok
    end
  end

  # Each unit is taken once, by the first power that reaches it.
  defp take(guids, player, ms, state) do
    new = Enum.reject(guids, &MapSet.member?(state.gardens.clearing, &1))

    {for(guid <- new, do: {:timer, {:gardens, {:cleared, guid}}, ms, player}),
     gardens(state, %{clearing: Enum.into(new, state.gardens.clearing)})}
  end

  # -- timers -----------------------------------------------------------------------------------------------------------

  @doc false
  def timer({:waits_in, name}, _data, _ctx, state) do
    if open?(state, @gardens[name].meet), do: stand(name, state), else: {[], state}
  end

  def timer({:cleared, guid}, player, ctx, state) do
    case Context.creature(ctx, guid) do
      %{alive?: true, max_health: health} ->
        killer = if Context.player(ctx, player), do: player
        {[harmable(guid), {:hurt, guid, max(health || 1, 1) * @blow, killer}], state}

      _ ->
        {[], state}
    end
  end

  def timer({:blooms, name}, _data, _ctx, state) do
    g = @gardens[name]

    {for(at <- g.places, do: {:spawn, g.crop, at, tag: {:crop, name}}) ++ [advance(g.bloom)],
     state}
  end

  # (a firework goes off as its unit comes: Creature2ActionSet 3377, on birth)
  def timer(:fireworks, _data, _ctx, state) do
    if open?(state, @celebrate) do
      {[
         {:despawn, {:spawned, :fireworks}},
         {:timer, {:gardens, :fireworks}, @firework_ms}
         | for(at <- @fireworks, do: {:spawn, @firework, at, tag: :fireworks, keep_height: true})
       ], state}
    else
      {[], state}
    end
  end

  def timer(_name, _data, _ctx, state), do: {[], state}

  defp gardens(state, changes), do: %{state | gardens: Map.merge(state.gardens, changes)}
  defp flat({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
end
