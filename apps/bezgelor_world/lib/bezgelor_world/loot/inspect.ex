defmodule BezgelorWorld.Loot.Inspect do
  @moduledoc """
  Read-only views of the loot tables for the admin portal: a creature's
  resolved table, where an item drops from, and a drop simulator (kill a
  creature N times and count what dropped). Nothing here touches a zone.
  """

  alias BezgelorData.{DungeonLoot, Loot}
  alias BezgelorWorld.Loot.{Config, Place, Profile, Roller}

  @doc """
  A creature's loot table at `level`: its profile, the tier's rates (with the
  realm multipliers), the credits range, the junk pool, the materials and the
  gear candidates per quality (none for a boss of a veteran dungeon:
  `BezgelorData.DungeonLoot`) up to the place's item level (`item_level_cap`, nil without one), with the boss's own list (`boss`). `{:error, :unknown_creature}` when unknown.
  """
  @spec creature_table(non_neg_integer(), pos_integer(), non_neg_integer() | nil) :: {:ok, map()} | {:error, atom()}
  def creature_table(creature_id, level, class_id \\ nil) do
    config = Config.get()

    case Profile.for_creature(creature_id, level, config) do
      nil ->
        {:error, :unknown_creature}

      profile ->
        profile = %{profile | place: Place.of_creature(profile), dungeon: DungeonLoot.world_of(creature_id)}
        list = Loot.boss_items(creature_id)
        # Who can use nothing of a boss's own list gets world gear as good (`Roller.as_high_as/3`).
        capped = if list == [], do: config, else: Roller.as_high_as(config, profile, list)
        tier = if profile.tier, do: Config.tier(config, profile.tier), else: %{}
        m = config.multipliers
        base = Roller.base_credits(profile, config) * m.credits
        spread = config.credits_spread

        gear =
          for q <- 3..6, into: %{} do
            band = config.gear_level_band
            items = q |> Loot.gear(level - band, level) |> Roller.within_cap(profile, capped)
            items = if class_id, do: Enum.filter(items, &Loot.usable_by?(&1, class_id)), else: items
            items = if profile.dungeon, do: [], else: items
            {q, %{count: length(items), sample: Enum.take(items, 8)}}
          end

        # A boss's own list, which a kill gives instead of the candidates; empty when the class can use none of it.
        boss = Enum.filter(list, &(class_id == nil or Loot.usable_by?(&1, class_id)))

        {:ok,
         %{
           profile: Map.from_struct(profile),
           lootable: Profile.lootable?(profile),
           tier: tier,
           multipliers: m,
           credits: %{min: round(base * (1 - spread)), max: round(base * (1 + spread))},
           junk: if(Profile.lootable?(profile), do: Roller.junk_pool(profile, config), else: []),
           materials: materials(profile),
           signs: Loot.signs() |> Enum.filter(&(&1.pl <= max(level, 1))) |> Enum.take(-7),
           gear: gear,
           item_level_cap: Map.get(capped.item_level_caps, profile.place),
           boss: boss,
           boss_list?: list != []
         }}
    end
  end

  defp materials(%Profile{body: body, family: family, level: level}) do
    kinds = Loot.body_materials(body || "")

    %{
      kinds: kinds,
      tiers: Map.new(kinds, fn k -> {k, Enum.filter(Loot.material_tiers(k), &(&1.pl <= max(level, 10)))} end),
      family_meat: Loot.family_meat(family || "")
    }
  end

  @doc """
  Where an item drops from: the families whose junk it is, the material kind
  it is a tier of, world-drop gear (its quality and required level), the bosses
  whose own list has it, signs.
  """
  @spec item_sources(non_neg_integer()) :: map()
  def item_sources(item_id) do
    junk =
      for {key, f} <- Loot.families(), Enum.any?(f.junk, &(&1.id == item_id)), do: %{family: key, body: f.body}

    generic =
      for body <- ~w(beast bird bug fish humanoid mechanical elemental plant strain treasure),
          Enum.any?(Loot.generic_junk(body), &(&1.id == item_id)),
          do: body

    materials =
      for kind <- ~w(leather pelt bone meat poultry bug_meat fish),
          item <- Loot.material_tiers(kind),
          item.id == item_id,
          do: %{kind: kind, power_level: item.pl}

    bosses = Loot.bosses_with(item_id)

    meats = for {key, f} <- Loot.families(), Enum.any?(Loot.family_meat(key), &(&1.id == item_id)), do: %{family: key, body: f.body}

    %{
      item_id: item_id,
      name: item_name(item_id),
      family_junk: junk,
      generic_junk: generic,
      materials: materials,
      family_meat: meats,
      sign: Enum.any?(Loot.signs(), &(&1.id == item_id)),
      gear: if(bosses == [], do: Loot.gear_item(item_id)),
      bosses: for(id <- bosses, do: %{creature_id: id, name: BezgelorData.Names.name(:creature, id)})
    }
  end

  @doc """
  Kill `creature_id` (at `level`) `n` times for a looter of `class_id` and
  count the drops: `%{kills, credits: %{total, min, max, mean}, by_source,
  by_quality, items: [%{item_id, name, quality, count, kills_with}]}`.
  `:seed` makes it repeatable.
  """
  @spec simulate(non_neg_integer(), pos_integer(), pos_integer(), keyword()) :: {:ok, map()} | {:error, atom()}
  def simulate(creature_id, level, n, opts \\ []) do
    n = n |> max(1) |> min(100_000)
    config = Config.get()

    case Profile.for_creature(creature_id, level, config) do
      nil ->
        {:error, :unknown_creature}

      profile ->
        profile = %{profile | place: Place.of_creature(profile), dungeon: DungeonLoot.world_of(creature_id)}
        # Seeds the calling process's generator (the portal's LiveView process).
        seed = Keyword.get(opts, :seed, :erlang.unique_integer([:positive]))
        :rand.seed(:exsss, {seed, seed + 1, seed + 2})
        classes = List.wrap(Keyword.get(opts, :class_id))
        kills = for _ <- 1..n, do: Roller.roll(profile, config: config, classes: classes, rand: &:rand.uniform/0)
        {:ok, summarize(profile, kills)}
    end
  end

  defp summarize(profile, kills) do
    n = length(kills)
    cash = for drops <- kills, d <- drops, d.kind == :cash, do: d.count
    items = for drops <- kills, d <- drops, d.kind == :item, do: d

    per_item =
      items
      |> Enum.group_by(& &1.item_id)
      |> Enum.map(fn {id, ds} ->
        %{item_id: id, name: item_name(id), quality: hd(ds).quality, source: hd(ds).source, count: Enum.sum(Enum.map(ds, & &1.count)), drops: length(ds)}
      end)
      |> Enum.sort_by(&{-&1.drops, &1.item_id})

    by_source =
      for source <- [:junk, :material, :sign, :gear, :path_resource, :decor, :fabkit], into: %{} do
        {source, Enum.count(kills, fn drops -> Enum.any?(drops, &(&1.source == source)) end) / n}
      end

    %{
      creature_id: profile.creature_id,
      name: profile.name,
      tier: profile.tier,
      level: profile.level,
      kills: n,
      credits: %{
        total: Enum.sum(cash),
        min: Enum.min(cash, fn -> 0 end),
        max: Enum.max(cash, fn -> 0 end),
        mean: if(cash == [], do: 0, else: Enum.sum(cash) / length(cash))
      },
      by_source: by_source,
      by_quality: items |> Enum.frequencies_by(& &1.quality) |> Map.new(fn {q, c} -> {q, c / n} end),
      items: per_item
    }
  end

  @doc "An item's English name, or \"Item <id>\"."
  def item_name(nil), do: "Credits"

  def item_name(item_id) do
    with {:ok, item} <- BezgelorData.get_item(item_id),
         {:ok, name} <- BezgelorData.get_text(item.name_text_id || 0) do
      String.replace(name, ~r/\{[^}]*\}/, "")
    else
      _ -> "Item #{item_id}"
    end
  end
end
