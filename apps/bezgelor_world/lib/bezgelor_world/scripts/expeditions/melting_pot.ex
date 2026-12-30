defmodule BezgelorWorld.Scripts.Expeditions.MeltingPot do
  @moduledoc """
  The Melting Pot (housing expedition, world 1896, public event 331): the soup of the Skeech, whose ingredients
  come back to life and whose guests do not wait for it.

  ## The run

    1. **Gathering** (objective 1893): a player takes one of the fourteen ingredients, carries it to the pot and
       stirs it in. Seven make the soup full. What an ingredient was comes out of the pot and attacks. Meanwhile
      **hungry Skeech** walk up and eat of the soup until somebody fights them (1963).
    2. **Simmering** (3288): 30 s.
    3. **The Sentient Soup** (1894), and **Chef Skeech's taste test** (3284), which ends the run.

  Two challenges make the medal. **The heat** (3289) rises from the first second to the end of the simmering, and
  each stir takes some of it away, with an ingredient or without; a soup that has got too hot stays burnt, and is worth
  bronze whatever went into it (`silver_needs` of the event's definition). **A recipe**
  (4390) is seven ingredients in their order: the nine cook books show the nine recipes. What is thrown in after the
  seventh, for what the Skeech ate, does not spoil it.

  The chef names the recipe, or what most of the ingredients taste of, or says that nobody can eat this. Silver is worth
  a decor and a bag of dye, gold the recipe's Happy Skeech Meal as well.

  The objectives, the recipes, the creatures and the lines are the client's; the course is what players wrote of it
  (`tools/research/housing_melting_pot.py`, docs/research/2026-12-25-housing-expeditions.md). The heat's pace, what a stir
  takes away and the Skeech's appetite are designed (docs/design/designed-values.md, "Housing expeditions").
  """
  use BezgelorWorld.Script, map: 1896

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Hazard
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Expeditions

  @world 1896
  @event 331

  @gather 1893
  @too_hot 3289
  @follow_recipe 4390
  @soup_boss 1894
  @taste 3284
  @simmer 3288

  @pot 38_735
  @spawnling 53_325
  # "Soup Ingredient": on whoever carries one.
  @carrying 41_028

  @soup_to_nuts 5616
  @gross 5617

  @tick_ms 1_000
  # From the chef's arrival to her verdict, and from it to the end.
  @tasting_ms 3_000
  @verdict_ms 5_000
  # The panel about the Skeech at the pot, and how long until it can show again (s); a recipe's.
  @eating_panel_ms 4_000
  @eating_again_s 10
  @recipe_panel_ms 20_000
  @panel_style 5

  @bystander %{passive: true, invulnerable: true, never_fights: true}

  @doc "The expedition's public event."
  def public_event, do: @event

  @impl true
  def on_load(ctx) do
    {actions, s} = Expeditions.start(ctx, @event)
    %{"creature" => book, "at" => at} = config("recipes")["book"]

    books =
      for {at, n} <- Enum.with_index(at),
          do: {:spawn, book, Expeditions.at(at), %{tag: {:book, n}, keep_height: true}}

    {actions ++ books ++ [{:timer, :tick, @tick_ms}],
     Map.merge(s, %{
       step: @gather,
       seconds: 0,
       # guid => what it is, of the units that can be refused
       units: %{},
       # guid => the ingredient they carry
       carried: %{},
       # the ingredients in the pot, the last one first
       thrown: [],
       soup: 0,
       heat: 0,
       burnt: false,
       # who has the meter on their screen
       meters: MapSet.new(),
       stood: %{},
       eaten_at: nil
     })}
  end

  # -- what players use ------------------------------------------------------------------

  # One at a time, and while the soup wants something; the pot until it has simmered.
  def refuses_unit?(player, unit, s) do
    case s.units[unit] do
      :ingredient -> s.step != @gather or is_map_key(s.carried, player)
      :pot -> s.step not in [@gather, @simmer]
      nil -> false
    end
  end

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @pot}, _kind, ctx),
    do: stir(player, Context.state(ctx))

  def on_activate(%{guid: player}, %{creature_id: creature, guid: unit}, _kind, ctx) do
    s = Context.state(ctx)

    cond do
      ingredient(creature) != nil ->
        {[], put_in(s.carried[player], creature)}

      n = Enum.find_index(0..8, &(unit in Context.spawned(ctx, {:book, &1}))) ->
        [panel(player, :informational, Enum.at(recipes(), n)["text"], @recipe_panel_ms)]

      true ->
        :ok
    end
  end

  # A stir cools the soup, and what the player carries goes in.
  defp stir(_player, %{step: step}) when step not in [@gather, @simmer], do: :ok

  defp stir(player, s) do
    s = %{s | heat: max(s.heat - config("heat")["stir"], 0)}

    case Map.pop(s.carried, player) do
      {ingredient, carried} when ingredient != nil and s.step == @gather ->
        {actions, s} = throw_in(ingredient, %{s | carried: carried})
        {[{:remove_aura, player, @carrying} | actions], s}

      _ ->
        {[], s}
    end
  end

  defp throw_in(ingredient, s) do
    s = %{s | thrown: [ingredient | s.thrown], soup: s.soup + config("soup")["each"]}
    {judged(s) ++ comes_out(ingredient) ++ soup(s), s}
  end

  # Said as soon as it is known: no recipe begins like this, or one is complete.
  defp judged(%{thrown: thrown}) when length(thrown) > 7, do: []

  defp judged(%{thrown: thrown}) do
    begun = Enum.reverse(thrown)

    cond do
      recipe_of(begun) != nil -> [{:public_event, :succeed, @event, @follow_recipe}]
      Enum.any?(recipes(), &List.starts_with?(&1["ingredients"], begun)) -> []
      true -> [{:public_event, :fail, @event, @follow_recipe}]
    end
  end

  # What the ingredient was, at one of the places round the pot.
  defp comes_out(ingredient) do
    places = config("ingredients")["at"]

    for [creature, count] <- ingredient(ingredient)["comes"] do
      at = places |> Enum.random() |> Expeditions.at()

      {:spawn, creature, Expeditions.ring(at, 1.2, count), %{tag: :reanimated}}
    end
  end

  defp soup(%{soup: soup}) do
    full = config("soup")["full"]

    [{:public_event, :set, @event, {@gather, min(soup, full)}}] ++
      if(soup >= full, do: [{:public_event, :succeed, @event, @gather}], else: [])
  end

  # -- the event ----------------------------------------------------------------------

  @impl true
  def on_public_event_objective(@event, @simmer, :active, 0, ctx) do
    s = Context.state(ctx)

    # Nothing more goes in, and there is nothing left for the Skeech.
    {for(p <- Map.keys(s.carried), do: {:remove_aura, p, @carrying}) ++
       [{:despawn, {:spawned, :skeech}}], %{s | step: @simmer, carried: %{}}}
  end

  def on_public_event_objective(@event, @soup_boss, :active, 0, ctx) do
    s = Context.state(ctx)
    %{"creature" => creature, "at" => at, "yaw" => yaw} = config("soup_monster")

    {meters(s.meters, s, :remove) ++
       [{:spawn, creature, Expeditions.at(at), %{tag: :soup, yaw: radians(yaw)}}],
     %{s | step: @soup_boss, meters: MapSet.new()}}
  end

  def on_public_event_objective(@event, @taste, :active, 0, ctx) do
    %{"creature" => creature, "way" => [from | way], "speed" => speed} = config("chef")

    # (what came out of the soup goes with it)
    {for(c <- Context.creatures(ctx, @spawnling), do: {:despawn, c.guid}) ++
       [
         {:spawn, creature, Expeditions.at(from), %{tag: :chef}},
         {:set_flags, {:spawned, :chef}, @bystander},
         {:move_path, {:spawned, :chef}, Enum.map(way, &Expeditions.at/1), speed}
       ], %{Context.state(ctx) | step: @taste}}
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@event, result, ctx) do
    s = Context.state(ctx)
    {actions, finished} = Expeditions.finish(ctx, @world, @event, result)
    rewards = if result == :success, do: rewards(ctx, s), else: []

    # Nobody has to fight their way out.
    {meters(s.meters, s, :remove) ++
       [{:despawn, {:spawned, :reanimated}} | actions] ++ rewards,
     %{finished | meters: MapSet.new()}}
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  defp rewards(ctx, s) do
    medal = Expeditions.medal(ctx, @event)
    recipe = recipe_of(s)

    for p <- Context.players(ctx),
        {medals, item} <- [
          {2, decor()},
          {2, config("rewards")["dye"]},
          {3, recipe && recipe["meal"]}
        ],
        medal >= medals and item != nil,
        do: {:give_item, p.guid, item, 1}
  end

  defp decor do
    decor = config("rewards")["decor"]
    decor |> Enum.flat_map(fn [item, weight] -> List.duplicate(item, weight) end) |> Enum.random()
  end

  # -- timers -----------------------------------------------------------------------------

  @impl true
  def on_timer(:tick, _data, ctx) do
    s = Context.state(ctx)
    s = %{s | seconds: s.seconds + 1, units: units(ctx, s)}

    {actions, s} =
      Enum.reduce([&heat/2, &skeech/2, &chef/2], {[], s}, fn step, {actions, s} ->
        {more, s} = step.(ctx, s)
        {actions ++ more, s}
      end)

    {actions ++ [{:timer, :tick, @tick_ms}], s}
  end

  def on_timer(:verdict, _data, ctx) do
    {line, awards} = verdict(Context.state(ctx))

    [{:say, {:spawned, :chef}, {:text_id, line}}, {:timer, :done, @verdict_ms}] ++
      for {achievement, bit} <- awards, p <- Context.players(ctx) do
        if bit, do: {:award, p.guid, achievement, bit}, else: {:award, p.guid, achievement}
      end
  end

  def on_timer(:done, _data, _ctx), do: [{:public_event, :succeed, @event, @taste}]
  def on_timer(_name, _data, _ctx), do: :ok

  # The pot and the ingredients stand from the start, and to the end.
  defp units(ctx, %{units: units}) when units == %{} do
    for {creature, kind} <- [
          {@pot, :pot} | for(i <- config("ingredients")["of"], do: {i["creature"], :ingredient})
        ],
        c <- Context.creatures(ctx, creature),
        into: %{},
        do: {c.guid, kind}
  end

  defp units(_ctx, %{units: units}), do: units

  # -- the heat --

  defp heat(ctx, %{step: step} = s) when step in [@gather, @simmer] do
    %{"limit" => limit, "each_s" => each} = config("heat")
    s = %{s | heat: min(s.heat + each, limit)}
    here = MapSet.new(Context.players(ctx), & &1.guid)

    shown =
      meters(MapSet.difference(here, s.meters), s, :enable) ++
        meters(MapSet.intersection(here, s.meters), s, :update)

    challenge =
      cond do
        s.burnt -> []
        s.heat >= limit -> [{:public_event, :fail, @event, @too_hot}]
        true -> [{:public_event, :set, @event, {@too_hot, s.heat}}]
      end

    {shown ++ challenge, %{s | meters: here, burnt: s.burnt or s.heat >= limit}}
  end

  defp heat(_ctx, s), do: {[], s}

  defp meters(players, s, action) do
    entry = Hazard.entry(config("heat")["hazard"])
    Enum.flat_map(players, &Hazard.packets(&1, entry, s.heat, action))
  end

  # -- the hungry Skeech --

  defp skeech(ctx, %{step: @gather} = s) do
    %{"first_s" => first, "every_s" => every, "most" => most} = k = config("skeech")
    here = Expeditions.living(ctx, :skeech)

    comes =
      if s.seconds >= first and rem(s.seconds - first, every) == 0 and length(here) < most do
        [from | _] = Enum.random(k["ways"])

        [
          {:spawn, k["creature"], Expeditions.at(from), %{tag: :skeech, faction: k["faction"]}}
        ]
      else
        []
      end

    {eating, away} =
      ctx
      |> Expeditions.free(here)
      |> Enum.split_with(&(Context.distance(&1.position, pot()) <= k["reach"]))

    {going, s} = Expeditions.standing(s, away)
    {eaten, s} = eat(s, min(k["eats"] * length(eating), s.soup), k["panel"])

    {comes ++ for(c <- going, do: {:move_path, c.guid, way(k, c), k["speed"]}) ++ eaten, s}
  end

  defp skeech(_ctx, s), do: {[], s}

  # Along the way whose nearest point it stands at, from there on (it can have been led away in a fight).
  defp way(%{"ways" => ways}, c) do
    ways
    |> Enum.flat_map(fn way ->
      way = Enum.map(way, &Expeditions.at/1)
      for n <- 0..(length(way) - 1), do: Enum.drop(way, n)
    end)
    |> Enum.min_by(&Context.distance(hd(&1), c.position))
    |> case do
      [last] -> [last]
      [_here | way] -> way
    end
  end

  # Those at the pot whom nobody fights eat.
  defp eat(s, 0, _panel), do: {[], s}

  defp eat(s, eaten, text) do
    tell? = s.eaten_at == nil or s.seconds - s.eaten_at >= @eating_again_s
    s = %{s | soup: s.soup - eaten, eaten_at: if(tell?, do: s.seconds, else: s.eaten_at)}
    {if(tell?, do: [panel(:players, :urgent, text, @eating_panel_ms)], else: []) ++ soup(s), s}
  end

  # -- the chef --

  defp chef(ctx, %{step: @taste} = s) do
    %{"way" => way} = config("chef")

    case Expeditions.unit(ctx, :chef) do
      %{position: at} = chef ->
        if Context.distance(at, way |> List.last() |> Expeditions.at()) <= 1.0,
          do:
            {[{:face, chef.guid, pot()}, {:timer, :verdict, @tasting_ms}], %{s | step: :tasting}},
          else: {[], s}

      nil ->
        {[], s}
    end
  end

  defp chef(_ctx, s), do: {[], s}

  # Her line, and the achievements it is worth.
  defp verdict(s) do
    %{"burnt" => gross, "flavours" => flavours} = config("verdict")

    case recipe_of(s) do
      _ when s.burnt ->
        {Enum.random(gross), [{@gross, nil}]}

      nil ->
        {flavours[flavour(s.thrown)], []}

      recipe ->
        {recipe["line"], [{@soup_to_nuts, Enum.find_index(recipes(), &(&1 == recipe))}]}
    end
  end

  # What most of them taste of; between two, the one that went in last.
  defp flavour(thrown) do
    flavours = Enum.map(thrown, &ingredient(&1)["flavour"])
    Enum.max_by(flavours, fn f -> Enum.count(flavours, &(&1 == f)) end)
  end

  # -- deaths, and who leaves -------------------------------------------------------------

  @impl true
  def on_unit_death(%{type: :player, guid: guid}, _killer, ctx) do
    {actions, s} = Expeditions.player_died(ctx)
    {drop(guid, s) ++ actions, %{s | carried: Map.delete(s.carried, guid)}}
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  defp drop(guid, s),
    do: if(is_map_key(s.carried, guid), do: [{:remove_aura, guid, @carrying}], else: [])

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx) do
    s = Context.state(ctx)

    {drop(guid, s) ++ meters(Enum.filter([guid], &(&1 in s.meters)), s, :clear),
     %{s | carried: Map.delete(s.carried, guid), meters: MapSet.delete(s.meters, guid)}}
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  # -- small things ------------------------------------------------------------------------

  defp recipes, do: config("recipes")["of"]
  defp recipe_of(%{thrown: thrown}), do: thrown |> Enum.reverse() |> Enum.take(7) |> recipe_of()
  defp recipe_of(begun), do: Enum.find(recipes(), &(&1["ingredients"] == begun))

  defp ingredient(creature),
    do: Enum.find(config("ingredients")["of"], &(&1["creature"] == creature))

  defp pot, do: Expeditions.at(config("soup")["pot"])

  defp panel(who, type, text, ms),
    do:
      {:packet, who,
       ServerStoryPanelCustomShow.new(type, text, duration_ms: ms, style: @panel_style)}

  defp config(part), do: Expeditions.config(@world)[part]
  defp radians(degrees), do: degrees * :math.pi() / 180
end
