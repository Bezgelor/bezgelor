defmodule BezgelorData.PrimalMatrix do
  @moduledoc """
  The Primal Matrix: the board of nodes a level 50 character buys with essences, and what they give. Pure
  functions over the client's tables PrimalMatrixNode and PrimalMatrixReward and a character's
  allocations, `%{node_id => times bought}`.

  The rules are the client's own (build 16042, its `MatrixWindow`):

    * the 120 nodes of type 0 and 2 can be bought, `maxAllocations` times each (444 in all); the 16 of
      type 1 are the middles of the clusters and only drawn;
    * a node is open when it is the starter node (flag 1) or one of its six neighbours was bought at least
      once (0x1406e4fc0; the offsets are at 0x140c49e40);
    * every purchase costs the node's price in the four essences (0x1406e4e00), and none is ever taken
      back: the client cannot lower a node below what the server says (0x1406e4e90), and warns that
      "The Primal Matrix does not issue refunds";
    * a save holds only what is added (0x1406e6910).

  What a node gives is its reward row for the character's class, once per purchase. The reward kinds are
  the client's CodeEnumPrimalMatrixRewardType (0x140c33d50): 2 an ability point, 3 an AMP point, 4 an
  ability, 5 a unit property. An ability is not read from the reward row but from the ability's own
  SpellLevel prerequisites (type 292), which also say which tiers the nodes open.

  Without the tables (a server whose data was extracted before they were added) there are no nodes:
  nothing can be bought and nothing is sent.
  """

  alias BezgelorData.{Abilities, Store}

  @type allocations :: %{pos_integer() => pos_integer()}

  # AccountCurrencyType ids of the essences: Crimson, Cobalt, Viridian, Violet.
  @costs [costRedEssence: 15, costBlueEssence: 16, costGreenEssence: 17, costPurpleEssence: 18]

  @center 1
  @starter 0x01
  @neighbours [{0, -1}, {1, -1}, {1, 0}, {0, 1}, {-1, 1}, {-1, 0}]

  @reward_ability_point 2
  @reward_amp_point 3
  @reward_unit_property 5

  @class_reward %{
    1 => :primalMatrixRewardIdWarrior,
    2 => :primalMatrixRewardIdEngineer,
    3 => :primalMatrixRewardIdEsper,
    4 => :primalMatrixRewardIdMedic,
    5 => :primalMatrixRewardIdStalker,
    7 => :primalMatrixRewardIdSpellslinger
  }

  @doc "The level a character needs to use the board (the client covers the window below it)."
  def min_level, do: 50

  @doc "The nodes that can be bought."
  @spec nodes() :: [map()]
  def nodes,
    do: Enum.reject(Store.list(:primal_matrix_nodes), &(&1.primalMatrixNodeTypeEnum == @center))

  @doc "A character's allocations, from its `primal_matrix` (JSON keys are strings). Empty for any other map."
  @spec allocations(map()) :: allocations()
  def allocations(%{primal_matrix: %{} = saved}) do
    for {id, count} <- saved, is_integer(count) and count > 0, into: %{} do
      {if(is_binary(id), do: String.to_integer(id), else: id), count}
    end
  end

  def allocations(_character), do: %{}

  @doc """
  The allocations with the `additions` (`[{node_id, times}]`) of one save, and what they cost, as
  `%{account_currency_id => amount}`. All or nothing. The order of the additions says nothing: a node may
  come before the neighbour that opens it.
  """
  @spec add(allocations(), [{non_neg_integer(), non_neg_integer()}]) ::
          {:ok, allocations(), %{pos_integer() => pos_integer()}}
          | {:error, :empty | :unknown_node | :invalid_count | :node_full | :node_locked}
  def add(_allocations, []), do: {:error, :empty}

  def add(allocations, additions) do
    nodes = Map.new(nodes(), &{&1.id, &1})

    with {:ok, added} <- merge(nodes, allocations, additions),
         :ok <- all_open(nodes, allocations, Map.keys(added)) do
      {:ok, Map.merge(allocations, added, fn _id, had, more -> had + more end),
       cost(nodes, added)}
    end
  end

  defp merge(nodes, allocations, additions) do
    Enum.reduce_while(additions, {:ok, %{}}, fn {id, count}, {:ok, added} ->
      total = Map.get(added, id, 0) + count

      cond do
        not is_map_key(nodes, id) ->
          {:halt, {:error, :unknown_node}}

        count < 1 ->
          {:halt, {:error, :invalid_count}}

        Map.get(allocations, id, 0) + total > nodes[id].maxAllocations ->
          {:halt, {:error, :node_full}}

        true ->
          {:cont, {:ok, Map.put(added, id, total)}}
      end
    end)
  end

  # Every new node must be reached from the starter node or from a node already bought.
  defp all_open(nodes, allocations, wanted) do
    bought =
      for id <- Map.keys(allocations), node = nodes[id], into: MapSet.new(), do: position(node)

    reach(Enum.map(wanted, &nodes[&1]), bought)
  end

  defp reach([], _bought), do: :ok

  defp reach(wanted, bought) do
    case Enum.split_with(wanted, &open?(&1, bought)) do
      {[], _locked} -> {:error, :node_locked}
      {open, locked} -> reach(locked, Enum.into(open, bought, &position/1))
    end
  end

  defp open?(node, bought) do
    {x, y} = here = position(node)

    Bitwise.band(node.flags, @starter) != 0 or here in bought or
      Enum.any?(@neighbours, fn {dx, dy} -> {x + dx, y + dy} in bought end)
  end

  # The table holds the signed coordinates as unsigned 32-bit numbers.
  defp position(node), do: {signed(node.positionX), signed(node.positionY)}

  defp signed(n) when n >= 0x8000_0000, do: n - 0x1_0000_0000
  defp signed(n), do: n

  defp cost(nodes, added) do
    for {id, count} <- added,
        {field, currency} <- @costs,
        price = Map.fetch!(nodes[id], field),
        price > 0,
        reduce: %{} do
      total -> Map.update(total, currency, price * count, &(&1 + price * count))
    end
  end

  @doc "What the allocations give a class: unit properties, ability tier points and AMP power."
  @spec rewards(pos_integer(), allocations()) :: %{
          properties: %{non_neg_integer() => float()},
          tier_points: non_neg_integer(),
          amp_power: non_neg_integer()
        }
  def rewards(_class, allocations) when allocations == %{},
    do: %{properties: %{}, tier_points: 0, amp_power: 0}

  def rewards(class, allocations) do
    for {id, count} <- allocations,
        {:ok, node} <- [Store.get(:primal_matrix_nodes, id)],
        field = @class_reward[class],
        {:ok, reward} <- [Store.get(:primal_matrix_rewards, Map.fetch!(node, field))],
        i <- 0..3,
        reduce: %{properties: %{}, tier_points: 0, amp_power: 0} do
      sum ->
        value = Map.fetch!(reward, :"value#{i}") * count

        case Map.fetch!(reward, :"primalMatrixRewardTypeEnum#{i}") do
          @reward_unit_property ->
            property = Map.fetch!(reward, :"objectId#{i}")
            update_in(sum.properties, &Map.update(&1, property, value, fn had -> had + value end))

          @reward_ability_point ->
            %{sum | tier_points: sum.tier_points + trunc(value)}

          @reward_amp_point ->
            %{sum | amp_power: sum.amp_power + trunc(value)}

          _ ->
            sum
        end
    end
  end

  # Prerequisite types: a matrix node, and a prerequisite made of others.
  @gate_node 292
  @gate_nested 11

  @doc """
  Do the allocations meet Prerequisite `id`? `nil` when it asks for anything but matrix nodes: it is then
  not a gate of the board. The class abilities of the board and their tiers have these on their SpellLevel
  rows: one of three nodes opens tier 1, two of them tiers 2 to 5, all three tiers 6 to 9.
  """
  @spec gate(non_neg_integer() | nil, allocations()) :: boolean() | nil
  def gate(id, _allocations) when id in [0, nil], do: nil

  def gate(id, allocations) do
    with {:ok, entry} <- Store.get_prerequisite(id),
         [_ | _] = met <-
           for(
             i <- 0..2,
             type = Map.get(entry, :"prerequisiteTypeId#{i}", 0),
             type != 0,
             do: condition(entry, i, type, allocations)
           ),
         false <- nil in met do
      # (bit 0 of the flags: any condition, else all)
      if Bitwise.band(Map.get(entry, :flags, 0), 1) == 1, do: Enum.any?(met), else: Enum.all?(met)
    else
      _ -> nil
    end
  end

  # Every such row in the tables asks "equal" with 1, of nodes that can be bought once.
  defp condition(entry, i, @gate_node, allocations),
    do: Map.get(allocations, Map.get(entry, :"objectId#{i}"), 0) >= Map.get(entry, :"value#{i}")

  defp condition(entry, i, @gate_nested, allocations),
    do: gate(Map.get(entry, :"objectId#{i}"), allocations)

  defp condition(_entry, _i, _type, _allocations), do: nil

  @doc "Does the board let a character of `class` hold the ability at `tier`? True for one it does not gate."
  @spec tier_open?(pos_integer(), non_neg_integer(), pos_integer(), allocations()) :: boolean()
  def tier_open?(class, spell4_base_id, tier, allocations) do
    spell4_id = Abilities.tier_spell4(spell4_base_id, tier)
    row = Enum.find(Store.get_class_spell_levels(class), &(&1.spell4Id == spell4_id))
    row == nil or gate(row.prerequisiteId, allocations) != false
  end

  @doc "`rewards/2` for a character."
  def character_rewards(character),
    do: rewards(Map.get(character, :class), allocations(character))
end
