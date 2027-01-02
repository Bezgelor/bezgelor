defmodule BezgelorWorld.Harvest.Tools do
  @moduledoc """
  Gathering tools and their tiers. NexusForever has none. The client's data
  (reference):

    * The tools are items of Item2Types 201 (Mining: Laser Pickaxes), 272
      (Survivalist: Laser Chainsaws) and 273 (Relic Hunter: Relic Blasters),
      five of each from Novice to Expert (power levels 10, 20, 30, 40, 50) and
      one Harvesting Multi-Tool (538, power level 50) for all three. They go in
      the **Tool slot** (ItemSlot 7 WeaponTool, EquippedItem 6; the Character
      window's "Tool" slot).
    * Each tool carries a Prerequisite on the tradeskill tiers (type 19 rows
      with Equal comparisons and a chain over the tiers). Their meaning is not
      settled (they read as "tier not reached" rather than "tier reached"), so
      they are **not enforced** when equipping.
    * Each tool's **activate spell** is the gathering spell ("Novice's Laser
      Pickaxe - Harvesting - Mining - Tier 1"): a channel that damages the node
      each pulse, 15% a pulse for the Novice pickaxe against 25% for the Expert
      one (channel time 10 s against 6.5 s). Without a tool there is no
      gathering spell to cast.

  A tool gathers nodes up to its tier, by a press and by attacking alike (GitHub #2990). Any damage breaks a
  node (`BezgelorWorld.Zone.Harvest`), and the tool's gathering spell is one way of doing it; without a tool
  for the tradeskill only nodes of tier 1 can be broken, as with the Novice one (`hit_check/2`).
  Pressing F on a node does need one: a node of a
  tradeskill that has tools (Mining, Survivalist, Relic Hunter; farming has none)
  is gathered that way only with a matching tool equipped, and a tool gathers
  nodes up to its tier (its power level / 10; the Multi-Tool tier 5; `check/2`).
  The press casts the tool's own channel on the node (`gathering_spell/2`), as retail did (GitHub #3226; the
  tools' tooltip: "Equip in your tool slot and right-click a mining node to use").
  A tool's own damage is the client's: each pulse of the 500 ms / 1 s channel
  takes a share of health that rises with the tool's tier (15, 18, 20, 22,
  25%). The share is of the node kind's base health at its level
  (`base_health/1`), not of the spawn's own: retail nodes of one kind spawn with
  2-4 steps of health, and a bigger one took more pulses of the same size. Such
  a pulse (`node_pulse?/3`) lands that share without the node's armor, so a
  node of its base health breaks in about 7, 6, 5, 5 or 4 pulses by tier; it is
  rolled as retail showed it, 95-103% spread, the player's critical hit and
  Multi-Hit (half the hit; `BezgelorWorld.Spell.DamageCalculator`, `rolls:`). `damage_multiplier/3` scales it by
  `config :bezgelor_world, gathering_tool_damage_multiplier: x` (1.0: as the
  client has it).
  """

  alias BezgelorData.Store

  @tool_slot 6
  @multi_tool 538
  @types %{13 => 201, 15 => 272, 18 => 273}
  # The Multi-Tool's activate spell (82517) only proxies one channel for each tradeskill, by the node's kind
  # (its three Proxy rows: "MTX - Quantum Laser Pickaxe", "- Quantum Laser Chainsaw", "- Quantum Relic Blaster").
  @multi_tool_channels %{13 => 82_522, 15 => 82_520, 18 => 82_526}

  @doc "The EquippedItem slot of the tool (6)."
  def slot, do: @tool_slot

  @doc "Does a gathering tradeskill (Mining 13, Survivalist 15, Relic Hunter 18) have a tool of its own?"
  @spec needs_tool?(non_neg_integer() | nil) :: boolean()
  def needs_tool?(tradeskill_id), do: Map.has_key?(@types, tradeskill_id)

  @doc "The configured multiplier on a gathering tool's damage to its nodes (1.0 when unset)."
  @spec configured_multiplier() :: float()
  def configured_multiplier do
    case Application.get_env(:bezgelor_world, :gathering_tool_damage_multiplier, 1.0) do
      x when is_number(x) and x >= 0 -> x / 1
      _ -> 1.0
    end
  end

  @doc """
  Is a hit of `spell4_id` by `attacker` on `victim` (`BezgelorWorld.Spell.Unit`
  snapshots) a pulse of the tool the player wears on a node of that tool's
  tradeskill? Ordinary attacks, another tool's node and creatures are not.
  """
  @spec node_pulse?(map(), map(), non_neg_integer()) :: boolean()
  def node_pulse?(%{entity_type: 5, creature_id: creature_id}, %{type: :player, character_id: cid}, spell4_id) do
    read = fn -> BezgelorDb.WornCache.equipped(cid) end

    with %{tradeskill_id: tradeskill} <- BezgelorWorld.Zone.Harvest.gathering_node(creature_id),
         {:ok, equipped} <- BezgelorWorld.Zone.Harvest.stored(cid, read),
         tool when is_integer(tool) <- equipped_tool(equipped),
         true <- matches?(tool, tradeskill) do
      spell4_id == gathering_spell(tool, tradeskill) or
        match?(%{spell4IdOnActivate: ^spell4_id}, Store.get_item_special(tool))
    else
      _ -> false
    end
  end

  def node_pulse?(_victim, _attacker, _spell4_id), do: false

  @doc """
  The channel (Spell4) the tool `item_id` gathers a node of the tradeskill with: its activate spell, or for the
  Multi-Tool the one that spell proxies for the tradeskill. Nil for no tool, or a tool of another tradeskill.
  """
  @spec gathering_spell(non_neg_integer() | nil, non_neg_integer() | nil) :: pos_integer() | nil
  def gathering_spell(item_id, tradeskill_id) do
    with true <-
           needs_tool?(tradeskill_id) and is_integer(item_id) and matches?(item_id, tradeskill_id),
         {:ok, %{type_id: type}} when type != @multi_tool <- Store.get(:items, item_id),
         %{spell4IdOnActivate: spell} when is_integer(spell) and spell > 0 <-
           Store.get_item_special(item_id) do
      spell
    else
      {:ok, %{type_id: @multi_tool}} -> Map.fetch!(@multi_tool_channels, tradeskill_id)
      _ -> nil
    end
  end

  @doc """
  The health a tool's pulse takes its share of: the node kind's BaseHealth row
  at the node's level (Creature2 with its level, archetype, difficulty and
  tier, without Stamina: `BezgelorWorld.CreatureProperties.base_health_row/2`),
  not the spawn's own. Retail nodes of one kind spawn with 2-4 times a step of
  health (bigger rocks give more chunks), yet a pulse of one tool takes the same
  amount off each: an Iron Node at level 10 has a BaseHealth row of about 2530,
  so a Novice pulse (15%) lands about 380, near retail's 383-410 a pulse on Iron
  of any size (with Stamina, 3083, it would be 462). Which value retail took is
  not in the client: designed, the closest. Nil when the creature has none; the
  pulse then takes its share of the node's own.
  """
  @spec base_health(map()) :: pos_integer() | nil
  def base_health(%{creature_id: id} = node) when is_integer(id) do
    case BezgelorWorld.CreatureProperties.base_health_row(id, Map.get(node, :level) || 1) do
      n when is_number(n) and n > 0 -> round(n)
      _ -> nil
    end
  rescue
    _ -> nil
  end

  def base_health(_node), do: nil

  @doc "The configured multiplier on such a pulse (`node_pulse?/3`), 1.0 for any other hit."
  @spec damage_multiplier(map(), map(), non_neg_integer()) :: float()
  def damage_multiplier(victim, attacker, spell4_id) do
    if node_pulse?(victim, attacker, spell4_id), do: configured_multiplier(), else: 1.0
  end

  @doc """
  Is this Spell4 a gathering tool's activate spell (the ItemSpecial spell4IdOnActivate of an item of
  a tool's Item2Type: the pickaxes', chainsaws', relic blasters' and the Multi-Tool's), or one of the
  Multi-Tool's channels?
  """
  @spec tool_spell?(non_neg_integer()) :: boolean()
  def tool_spell?(spell4_id), do: MapSet.member?(tool_spells(), spell4_id)

  @doc "Build the tool spell set now, not at the first gathering node."
  @spec warm() :: :ok
  def warm do
    tool_spells()
    :ok
  end

  defp tool_spells do
    case :persistent_term.get({__MODULE__, :tool_spells}, nil) do
      nil ->
        spells =
          for item <- Store.list(:items),
              tool_type?(Map.get(item, :type_id)),
              %{spell4IdOnActivate: spell} <- [Store.get_item_special(item.id)],
              is_integer(spell) and spell > 0,
              into: MapSet.new(Map.values(@multi_tool_channels)),
              do: spell

        if MapSet.size(spells) > 0, do: :persistent_term.put({__MODULE__, :tool_spells}, spells)
        spells

      spells ->
        spells
    end
  end

  @doc "Is this an Item2Type of a gathering tool?"
  @spec tool_type?(non_neg_integer()) :: boolean()
  def tool_type?(type_id), do: type_id in Map.values(@types) or type_id == @multi_tool

  @doc "The tier (1-5) of a tool item: its power level / 10 (0 for a test tool)."
  @spec tier(non_neg_integer()) :: 0..5
  def tier(item_id) do
    case Store.get(:items, item_id) do
      {:ok, %{power_level: pl}} when is_integer(pl) -> pl |> div(10) |> min(5)
      _ -> 0
    end
  end

  @doc "Does the tool item work for the tradeskill?"
  @spec matches?(non_neg_integer(), non_neg_integer()) :: boolean()
  def matches?(item_id, tradeskill_id) do
    case Store.get(:items, item_id) do
      {:ok, %{type_id: type}} -> type == @multi_tool or Map.get(@types, tradeskill_id) == type
      _ -> false
    end
  end

  @doc """
  May a character gather a node (`%{tradeskill_id, tier}` from `Tradeskills.harvest_node/1`)
  with the tool in `tool_item_id` (nil: none equipped)? `:ok`, `{:error, :no_tool}`
  or `{:error, :tool_tier}`.
  """
  @spec check(map() | nil, non_neg_integer() | nil) :: :ok | {:error, :no_tool | :tool_tier}
  def check(nil, _tool), do: :ok

  def check(%{tradeskill_id: ts, tier: tier}, tool) do
    cond do
      not needs_tool?(ts) -> :ok
      tool == nil or not matches?(tool, ts) -> {:error, :no_tool}
      tier(tool) < (tier || 1) -> {:error, :tool_tier}
      true -> :ok
    end
  end

  @doc """
  May a character break a node (`%{tradeskill_id, tier}`) by attacking it with the tool in `tool_item_id` (nil:
  none for the tradeskill)? A node of tier 1 breaks with anything; one above it asks for what a press does
  (`check/2`), so that taking the tool off is no way round it (docs/design/designed-values.md, "Gathering tools
  and group harvest").
  """
  @spec hit_check(map() | nil, non_neg_integer() | nil) :: :ok | {:error, :no_tool | :tool_tier}
  def hit_check(info, tool), do: if(tiered?(info), do: check(info, tool), else: :ok)

  @doc "Does breaking this node depend on the tool: a node of a tradeskill with tools, above tier 1?"
  @spec tiered?(map() | nil) :: boolean()
  def tiered?(%{tradeskill_id: ts, tier: tier}) when is_integer(tier) and tier > 1,
    do: needs_tool?(ts)

  def tiered?(_info), do: false

  # The Tool slot is EquippedItem 6; slot 7 is also looked at for a tool (ItemSlot 7, WeaponTool).
  @tool_slots [@tool_slot, 7]

  @doc """
  The item id of the character's equipped tool, from its equipped items
  (`BezgelorDb.Schema.InventoryItem` rows or maps with `:slot, :item_id`).
  """
  @spec equipped_tool([map()]) :: non_neg_integer() | nil
  def equipped_tool(equipped), do: Enum.find_value(equipped, fn i -> if i.slot in @tool_slots, do: i.item_id end)

  @doc "The equipped tool that works for the tradeskill (`matches?/2`), nil when there is none."
  @spec equipped_tool([map()], non_neg_integer()) :: non_neg_integer() | nil
  def equipped_tool(equipped, tradeskill_id) do
    Enum.find_value(equipped, fn i ->
      if i.slot in @tool_slots and matches?(i.item_id, tradeskill_id), do: i.item_id
    end)
  end

  @doc """
  `equipped_tool/2` of what the character wears now. Every hit on a node asks for it, twice for each node an attack
  reaches, so it comes from `BezgelorDb.WornCache`, which a change of equipment empties, not from the database.
  """
  @spec worn_tool(integer(), non_neg_integer()) :: non_neg_integer() | nil
  def worn_tool(character_id, tradeskill_id),
    do: character_id |> BezgelorDb.WornCache.equipped() |> equipped_tool(tradeskill_id)
end
