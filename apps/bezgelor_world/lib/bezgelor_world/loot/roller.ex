defmodule BezgelorWorld.Loot.Roller do
  @moduledoc """
  Rolls a creature's loot (pure; the random source is a function, so tests and
  the portal's drop simulator can seed it). Tables come from
  `BezgelorData.Loot` (generated from the client tables), rates from
  `BezgelorWorld.Loot.Config` (designed, in `docs/design/designed-values.md`).

  One kill gives, for one looting party (a player, or a group):

    * **credits**, always: factor x level^exponent x difficulty weight, +-spread,
      times the realm credits multiplier;
    * **junk** (tier chance, up to `junk_max`): the family's grey and white
      items ("Gnarled Yeti Claws", "Tuft of Yeti Fur") whose power level is
      near the creature's level; families with none use generic junk of their
      body type (humanoids: insignia, keepsakes, fetishes);
    * **materials** (beasts, birds, bugs, fish): a survivalist material of the
      body type (leather, pelt, bone, meat; poultry; bug meat; fish), the
      highest tier at or below the level, or a meat named after the family;
    * **a sign** (tier chance): a runecrafting elemental sign of the level's tier;
    * **gear**: pieces of the world gear pool (`Loot.gear/3`) of the rolled quality
      whose required level is within the band below the creature's level and
      whose item level is within the cap of the place (`BezgelorWorld.Loot.Place`),
      usable by the looter (`:classes`) - armor weight and weapon by
      ItemProficiency, and the faction an item asks for - for the `smart_loot`
      share of rolls. A rare or world boss with a list of its own
      (`Loot.boss_items/1`) gives as many pieces as its tier does, and when that
      is none, one with the realm gear multiplier as its chance, from that list
      by the recorded counts. A boss of a veteran dungeon gives none: each player
      has an item of the dungeon's own instead (`own/3`). A boss of a veteran adventure gives none: the adventure's
      own come from its stages (`stage/4`), and in Bay of Betrayal from its fights;
    * **housing decor**, in the recorded proportion to gear: of the open world's list,
      and of a boss's own (`BezgelorWorld.Loot.DecorFinds`);
    * **path resources**: the Settler hub resource items (PathSettlerHub
      item2IdResource00-02) an archived Jabbithole page lists for this
      creature, each at that page's recorded share (count / of). These are
      reference drops, not a designed rate; Item2 has no field that requires
      a player path, so any looter can get one.

  Quest items aren't rolled here: `BezgelorWorld.Zone.PlayerQuests.quest_drops/2`.
  """

  alias BezgelorData.{AdventureLoot, DungeonLoot, Loot, ScaledItems}
  alias BezgelorWorld.Loot.{Config, DecorFinds, Place, Profile}

  # The lowest quality of the gear pool (Good).
  @lowest_gear 3

  # The item level of a veteran dungeon's own items, at every Prime level (`BezgelorWorld.Loot.PrimeCopy`).
  @dungeon_level 80

  @type drop :: %{
          optional(:attrs) => ScaledItems.saved(),
          kind: :cash | :item,
          item_id: non_neg_integer(),
          count: pos_integer(),
          quality: non_neg_integer(),
          source:
            :credits
            | :junk
            | :material
            | :sign
            | :gear
            | :path_resource
            | :decor
            | :fabkit
            | :personal
            | :stage
            | :medal
        }

  @doc """
  The drops of one kill. Options: `:config` (default `Config.get/0`),
  `:classes` (the looters, `looter/1` or a class id, for smart loot; one is picked per gear
  roll), `:rand` (a 0-arity function returning a float in [0, 1)).
  """
  @spec roll(Profile.t() | nil, keyword()) :: [drop()]
  def roll(profile, opts \\ [])

  def roll(%Profile{} = profile, opts) do
    if Profile.lootable?(profile) do
      config = Keyword.get_lazy(opts, :config, &Config.get/0)
      rand = Keyword.get(opts, :rand, &:rand.uniform/0)
      classes = Keyword.get(opts, :classes, [])
      tier = Config.tier(config, profile.tier)
      m = Map.get(config, :multipliers, %{})

      List.flatten([
        credits(profile, config, m, rand),
        junk(profile, config, tier, m, rand),
        materials(profile, config, tier, m, rand),
        sign(profile, tier, m, rand),
        gear(profile, config, tier, m, classes, rand),
        path_resource_drops(profile, rand),
        DecorFinds.kill(profile, tier, Map.get(m, :gear, 1.0), DecorFinds.scale(config), rand)
      ])
    else
      # (a thing with no family, of which an archived page lists a Settler's resources, gives these alone: the Squirg Burrow)
      path_resource_drops(profile, Keyword.get(opts, :rand, &:rand.uniform/0))
    end
  end

  def roll(_profile, _opts), do: []

  @doc """
  The items a kill gives each player for themselves, beside `roll/2`'s for the party: one of each the config lists for
  the creature (`personal`, none by default). An id the client has no item for is left out.
  """
  @spec personal(Profile.t(), map()) :: [drop()]
  def personal(%Profile{creature_id: creature_id}, config) do
    for id <- config |> Map.get(:personal, %{}) |> Map.get(creature_id, []),
        {:ok, item} <- [BezgelorData.get_item(id)],
        do: item_drop(%{id: id, q: item.quality_id}, 1, :personal)
  end

  @doc """
  The item a boss of a veteran dungeon gives one player for themselves (`BezgelorData.DungeonLoot`): one of its share that
  the looter (`looter/1`) can equip, each as likely, with the level of its copy in `attrs`. Always one, whatever the realm
  gear multiplier; none from any other creature, and none for a player whose class is not known.
  """
  @spec own(Profile.t(), Loot.looter(), (-> float())) :: [drop()]
  def own(%Profile{dungeon: nil}, _looter, _rand), do: []

  def own(%Profile{dungeon: world, creature_id: creature_id}, looter, rand) do
    with [_ | _] = items <- DungeonLoot.items_for(world, creature_id, looter),
         item = pick(items, rand),
         {:ok, attrs} <- ScaledItems.at_level(item.id, @dungeon_level) do
      [%{id: item.id, q: attrs.item_quality} |> item_drop(1, :personal) |> Map.put(:attrs, attrs)]
    else
      _ -> []
    end
  end

  @doc """
  The gear a won stage of the veteran adventure in `world` gives its group, to be shared by its loot rules: as many pieces as
  a group's boss (two, and as often as not a third) or the adventure's own number (`AdventureLoot.pieces/1`), of the
  adventure's own items (`BezgelorData.AdventureLoot`).
  """
  @spec stage(term(), [Loot.looter()], map(), (-> float())) :: [drop()]
  def stage(world, looters, config, rand) do
    tier = Config.tier(config, :group_boss)
    gm = config |> Map.get(:multipliers, %{}) |> Map.get(:gear, 1.0)
    pieces = AdventureLoot.pieces(world) || length(qualities(tier, gm, rand))
    adventure_items(world, pieces, looters, rand, :stage)
  end

  @doc """
  The gear a finished veteran adventure gives its group for the medal (0 none, 1 bronze, 2 silver, 3 gold), beside
  `stage/4`'s and shared alike: one piece for each step.
  """
  @spec adventure_medal(term(), 0..3, [Loot.looter()], (-> float())) :: [drop()]
  def adventure_medal(world, medal, looters, rand) when medal in 0..3, do: adventure_items(world, medal, looters, rand, :medal)

  # For each piece one of the looters (those who can roll) is drawn, then one item that they can equip, each as likely. So
  # somebody can always wear a piece, and an item can come twice.
  defp adventure_items(world, pieces, looters, rand, source) do
    looters = Enum.reject(looters, &is_nil/1)

    for _ <- List.duplicate(nil, pieces),
        looters != [],
        items = AdventureLoot.items_for(world, pick(looters, rand)),
        items != [],
        item = pick(items, rand),
        do: item_drop(%{id: item.id, q: item.quality_id}, 1, source)
  end

  # -- credits ----------------------------------------------------------------------

  @doc "The credits (copper) of a kill before the spread: factor x level^exponent x weight."
  @spec base_credits(Profile.t(), map()) :: float()
  def base_credits(%Profile{level: level, weight: weight}, config),
    do: config.credits_factor * :math.pow(level, config.credits_exponent) * weight

  defp credits(profile, config, m, rand) do
    base = base_credits(profile, config)

    if base > 0 do
      spread = config.credits_spread
      amount = round(base * (1 - spread + 2 * spread * rand.()) * Map.get(m, :credits, 1.0))
      if amount > 0, do: [%{kind: :cash, item_id: 1, count: max(amount, 1), quality: 0, source: :credits}], else: []
    else
      []
    end
  end

  # -- junk --------------------------------------------------------------------------

  defp junk(profile, config, tier, m, rand) do
    if chance?(tier.junk * Map.get(m, :junk, 1.0), rand) do
      pool = junk_pool(profile, config)
      count = 1 + pick_int(Map.get(tier, :junk_max, 1), rand)

      if pool == [],
        do: [],
        else: for(_ <- 1..count, do: item_drop(pick(pool, rand), 1, :junk))
    else
      []
    end
  end

  @doc "The junk a profile can drop (family items near its level, or generic ones)."
  @spec junk_pool(Profile.t(), map()) :: [map()]
  def junk_pool(%Profile{family: family, body: body, level: level}, config) do
    family_junk = if family == "humanoid", do: [], else: (Loot.family(family) || %{junk: []}).junk
    items = if family_junk == [], do: Loot.generic_junk(body || ""), else: family_junk
    near_level(items, level, config.junk_band_below, config.junk_band_above)
  end

  # Items whose power level is within the band; else the nearest power level.
  defp near_level([], _level, _below, _above), do: []

  defp near_level(items, level, below, above) do
    case Enum.filter(items, &(&1.pl >= level - below and &1.pl <= level + above)) do
      [] ->
        nearest = items |> Enum.map(&abs(&1.pl - level)) |> Enum.min()
        Enum.filter(items, &(abs(&1.pl - level) == nearest))

      within ->
        within
    end
  end

  # -- materials ---------------------------------------------------------------------

  defp materials(%Profile{body: body} = profile, config, tier, m, rand) do
    kinds = Loot.body_materials(body || "")

    if kinds != [] and chance?(tier.material * Map.get(m, :materials, 1.0), rand) do
      kind = pick(kinds, rand)
      count = 1 + pick_int(Map.get(tier, :material_max, 1), rand)

      case material_item(profile, kind, config, rand) do
        nil -> []
        item -> [item_drop(item, count, :material)]
      end
    else
      []
    end
  end

  @doc "The material of a kind a profile drops (family meat or the level's tier), or nil."
  @spec material_item(Profile.t(), String.t(), map(), (-> float())) :: map() | nil
  def material_item(%Profile{family: family, level: level}, kind, config, rand) do
    family_meat = if kind in ["meat", "poultry", "bug_meat", "fish"], do: Loot.family_meat(family || ""), else: []

    if family_meat != [] and chance?(config.family_meat_chance, rand) do
      pick(near_level(family_meat, level, 99, 5), rand)
    else
      tier_at(Loot.material_tiers(kind), level, rand)
    end
  end

  # The highest tier at or below the level (the lowest when the level is below all).
  defp tier_at([], _level, _rand), do: nil

  defp tier_at(items, level, rand) do
    below = Enum.filter(items, &(&1.pl <= level))
    pl = if below == [], do: Enum.min_by(items, & &1.pl).pl, else: Enum.max_by(below, & &1.pl).pl
    items |> Enum.filter(&(&1.pl == pl)) |> pick(rand)
  end

  # -- signs -------------------------------------------------------------------------

  defp sign(%Profile{level: level}, tier, m, rand) do
    if chance?(Map.get(tier, :sign, 0) * Map.get(m, :materials, 1.0), rand) do
      case tier_at(Loot.signs(), level, rand) do
        nil -> []
        item -> [item_drop(item, 1, :sign)]
      end
    else
      []
    end
  end

  # -- gear --------------------------------------------------------------------------

  defp gear(%Profile{dungeon: world}, _config, _tier, _m, _classes, _rand) when world != nil,
    do: []

  # A fight of a veteran adventure: none, or as many pieces as its tier rolls, of the adventure's own.
  defp gear(%Profile{adventure: world} = profile, _config, tier, m, classes, rand) when world != nil do
    if AdventureLoot.from_fight?(world, profile.creature_id),
      do: adventure_items(world, length(qualities(tier, Map.get(m, :gear, 1.0), rand)), classes, rand, :gear),
      else: []
  end

  defp gear(profile, config, tier, m, classes, rand) do
    gm = Map.get(m, :gear, 1.0)
    pieces = qualities(tier, gm, rand)
    list = Loot.boss_items(profile.creature_id)
    # (a boss with a list of its own: when the tier gives no piece, one with the realm gear multiplier as its chance; the
    # quality stands for a looter who can use none of the list)
    pieces = if pieces == [] and list != [] and chance?(gm, rand), do: [3], else: pieces

    for quality <- pieces,
        item = piece(list, profile, quality, config, classes, rand),
        item != nil,
        do: item_drop(item, 1, :gear)
  end

  # The pieces of gear a tier gives, by their quality: those rolled, then the guaranteed ones.
  defp qualities(tier, gm, rand) do
    rolls = Map.get(tier, :gear_rolls, 0)
    bands = Map.get(tier, :gear, [])

    rolled =
      for _ <- List.duplicate(nil, rolls),
          quality = roll_quality(bands, gm, rand),
          quality != nil,
          do: quality

    guaranteed =
      for _ <- List.duplicate(nil, Map.get(tier, :gear_guaranteed, 0)),
          do: weighted(Map.get(tier, :gear_weights, []), rand)

    Enum.reject(rolled ++ guaranteed, &is_nil/1)
  end

  @doc """
  The quality one gear roll gives: `bands` is `[{quality, chance}]` (best
  first); a single draw falls in one band or none. `nil` = no gear.
  """
  @spec roll_quality([{pos_integer(), float()}], float(), (-> float())) :: pos_integer() | nil
  def roll_quality(bands, multiplier, rand) do
    r = rand.()

    bands
    |> Enum.sort_by(fn {q, _} -> -q end)
    |> Enum.reduce_while(0.0, fn {q, p}, acc ->
      acc = acc + p * multiplier
      if r < acc, do: {:halt, {:q, q}}, else: {:cont, acc}
    end)
    |> case do
      {:q, q} -> q
      _ -> nil
    end
  end

  # One piece: of the world pool, or of the boss's own list. One looter is drawn for it, who gets world gear when the list
  # has nothing for them.
  defp piece([], profile, quality, config, classes, rand), do: gear_item(profile, quality, config, classes, rand)

  defp piece(list, profile, quality, config, classes, rand) do
    looter = if classes != [] and chance?(config.smart_loot, rand), do: pick(classes, rand)

    case Enum.filter(list, &(looter == nil or Loot.usable_by?(&1, looter))) do
      [] -> world_piece(profile, quality, as_high_as(config, profile, list), looter, rand)
      items -> weighted(Enum.map(items, &{&1, &1.n}), rand)
    end
  end

  @doc """
  The config with the cap of the profile's place raised to the best piece of `list`. A boss with a list of its own is
  outside the place's cap: who can use nothing of the list gets world gear as good.
  """
  @spec as_high_as(map(), Profile.t(), [map(), ...]) :: map()
  def as_high_as(config, %Profile{place: place}, list) do
    best = list |> Enum.map(& &1.pl) |> Enum.max()
    Map.update(config, :item_level_caps, %{}, fn caps -> Map.replace_lazy(caps, place, &max(&1, best)) end)
  end

  @doc "The looter a character is for `:classes`: its class with its faction, or nil without a class."
  @spec looter(map() | nil) :: Loot.looter()
  def looter(%{class: class, faction_id: faction}) when is_integer(class) and is_integer(faction), do: {class, faction}
  def looter(%{class: class}), do: class
  def looter(_character), do: nil

  @doc "A gear item of `quality` for a profile and its looters (`looter/1` or a class id), or nil."
  @spec gear_item(Profile.t(), pos_integer(), map(), [Loot.looter()], (-> float())) :: map() | nil
  def gear_item(%Profile{} = profile, quality, config, classes, rand) do
    looter = if classes != [] and chance?(config.smart_loot, rand), do: pick(classes, rand)
    world_piece(profile, quality, config, looter, rand)
  end

  defp world_piece(%Profile{level: level} = profile, quality, config, class, rand) do
    band = config.gear_level_band
    usable = fn items -> if class, do: Enum.filter(items, &Loot.usable_by?(&1, class)), else: items end

    candidates =
      case usable.(Loot.gear(quality, level - band, level)) do
        [] -> usable.(Loot.gear(quality, level - band - config.gear_widen, level + config.gear_widen))
        found -> found
      end

    case within_cap(candidates, profile, config) do
      # A quality that has no piece so low (legendary begins at 56) gives one of the next below.
      [] when candidates != [] and quality > @lowest_gear -> world_piece(profile, quality - 1, config, class, rand)
      [] -> nil
      items -> pick(items, rand)
    end
  end

  @doc """
  The pieces of gear that may come from where the profile's creature is killed, by their item level, and those it is
  recorded with (`Place.recorded/1`).
  """
  @spec within_cap([map()], Profile.t(), map()) :: [map()]
  def within_cap(items, %Profile{place: place, creature_id: creature_id}, config) do
    case config |> Map.get(:item_level_caps, %{}) |> Map.get(place) do
      nil ->
        items

      cap ->
        recorded = Place.recorded(creature_id)
        Enum.filter(items, &(&1.pl <= cap or &1.id in recorded))
    end
  end

  # -- path resources ----------------------------------------------------------------

  @doc """
  The path resource drops of a creature: the Settler hub resource items an
  archived Jabbithole page lists for it, each an independent draw at the
  page's recorded share (count / of). Item2 carries no path requirement, so
  the roll does not depend on the looter's path.
  """
  @spec path_resource_drops(Profile.t(), (-> float())) :: [drop()]
  def path_resource_drops(%Profile{creature_id: creature_id}, rand) do
    for row <- Loot.path_resource_drops(creature_id),
        rand.() < row.chance,
        do: item_drop(%{id: row.item_id, q: row.quality}, 1, :path_resource)
  end

  # -- helpers -----------------------------------------------------------------------

  defp item_drop(item, count, source) do
    quality =
      Map.get(item, :q) ||
        case BezgelorData.get_item(item.id) do
          {:ok, i} -> i.quality_id
          _ -> 1
        end

    %{kind: :item, item_id: item.id, count: count, quality: quality, source: source}
  end

  defp chance?(p, rand), do: p >= 1.0 or (p > 0 and rand.() < p)

  defp pick([one], _rand), do: one
  defp pick(list, rand), do: Enum.at(list, pick_int(length(list), rand))

  # 0..n-1
  defp pick_int(n, _rand) when n <= 1, do: 0
  defp pick_int(n, rand), do: min(trunc(rand.() * n), n - 1)

  defp weighted([], _rand), do: nil

  defp weighted(weights, rand) do
    total = weights |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    r = rand.() * total

    Enum.reduce_while(weights, 0, fn {q, w}, acc ->
      if r < acc + w, do: {:halt, {:q, q}}, else: {:cont, acc + w}
    end)
    |> case do
      {:q, q} -> q
      _ -> weights |> List.last() |> elem(0)
    end
  end
end
