defmodule BezgelorWorld.Warplots.Rules do
  @moduledoc """
  Warplot rules, pure: what a new warplot has and what a warparty rank may do in it.

  The permissions are GuildPermission.tbl's own for warparties (`Guild.Permissions`): placing, upgrading, removing and
  repairing plugs each have a bit of their own, and so has the decor.
  """

  alias BezgelorData.Housing, as: HousingData
  alias BezgelorData.Warplots, as: Data
  alias BezgelorWorld.Guild.Permissions
  alias BezgelorWorld.Housing.Plugs
  alias BezgelorWorld.Housing.Rules, as: HousingRules

  @warparty 3

  # What a new warparty has. The game's PvP lead gave the number on the forum in March 2014 ("from 300 to 500"), and
  # players of the live game had 500 in October 2014 and February 2015.
  @starting_coins 500

  # Item2Category 121: the kits that warplot plugs ask for ("FABkit").
  @kit_category 121

  # Nobody outside the warparty: a member's relation passes whatever the level (`Housing.Rules.may_visit?/2`).
  @private 3

  @type relation :: {:warparty, non_neg_integer()} | :visitor

  # ClientHousingPlugUpdate operations => the permission each asks for.
  @place 1
  @remove 2
  @operations %{@place => :add_plug, @remove => :remove_plug, 4 => :repair_plug}

  # ServerHousingResult: InvalidPermissions, Plug_InvalidPlug.
  @no_permission 14
  @invalid_plug 33

  @doc "The guild_data columns a new guild of `type` starts with: a warparty's War Coins."
  @spec founding(integer()) :: map()
  def founding(@warparty), do: %{war_coins: @starting_coins}
  def founding(_type), do: %{}

  @doc """
  Does a warparty of `members` members have a bank that opens? 10 are needed, as the game's own tutorial and feature
  notes said (`config :bezgelor_world, :warparty_bank_members`). Buying at the warplot vendor doesn't ask.
  """
  @spec bank_opens?(non_neg_integer()) :: boolean()
  def bank_opens?(members),
    do: members >= Application.get_env(:bezgelor_world, :warparty_bank_members, 10)

  @doc """
  How many members of a warparty have to be online for it to queue for a battle, and in the queue for it to be matched:
  10, as the patch notes of July 2014 have it (`config :bezgelor_world, :warplot_queue_members`).
  """
  @spec queue_members() :: pos_integer()
  def queue_members, do: Application.get_env(:bezgelor_world, :warplot_queue_members, 10)

  @doc """
  Has the operator opened the battles' queue (`config :bezgelor_world, :warplot_battles`; `WARPLOT_BATTLES=on` at the
  start, `/c warplot queue open` on a running server)? Closed unless they did: designed, until a battle has been played
  by full teams.
  """
  @spec battles_open?() :: boolean()
  def battles_open?, do: Application.get_env(:bezgelor_world, :warplot_battles, false) == true

  @doc """
  May an item go into a warparty's bank? Its boss tokens and its warplot kits, what a warplot uses. Nothing can be taken
  out, so anything else would be lost: designed, as the live game let players lose it.
  """
  @spec bankable?(non_neg_integer()) :: boolean()
  def bankable?(item_id), do: Data.token_of_item(item_id) != nil or kit?(item_id)

  defp kit?(item_id) do
    match?({:ok, %{category_id: @kit_category}}, BezgelorData.get_item(item_id)) and
      Enum.any?(Data.plugs(), fn plug ->
        Enum.any?(Plugs.cost(plug), fn slot ->
          Enum.any?(slot.items, &(elem(&1, 0) == item_id))
        end)
      end)
  end

  @doc "The residence columns of a new warplot."
  @spec new_warplot(String.t()) :: map()
  def new_warplot(warparty_name) do
    Map.merge(HousingRules.default_remodel(), %{
      property_info_id: Data.home_property(),
      name: warparty_name,
      privacy_level: @private
    })
  end

  @doc """
  The nine plots of a new warplot (HousingPlotInfo of its property): the foundation plug on its plot, the others empty,
  each the way the property faces. A plug has a world per facing, and only the property's is drawn for this map.
  """
  @spec default_plots() :: [map()]
  def default_plots do
    {foundation_plot, foundation_plug} = Data.foundation()

    for plot <- HousingRules.default_plots(Data.home_property()) do
      if plot.index == foundation_plot,
        do: %{
          plot
          | plug_item_id: foundation_plug,
            plug_facing: facing(),
            build_state: HousingRules.build_complete()
        },
        else: %{plot | plug_facing: facing()}
    end
  end

  @doc "The way a warplot's plugs face: its property's (HousingPropertyInfo.housingFacingEnum)."
  @spec facing() :: 0..3
  def facing do
    case HousingData.property(Data.home_property()) do
      %{housingFacingEnum: facing} -> HousingRules.facing(facing)
      _ -> HousingRules.facing(nil)
    end
  end

  @doc "Does the relation's rank have this permission (`Guild.Permissions` name)?"
  @spec may?(relation(), atom()) :: boolean()
  def may?({:warparty, mask}, permission), do: Permissions.has?(mask, permission)
  def may?(_, _permission), do: false

  @doc """
  May the relation do operation `operation` of a ClientHousingPlugUpdate (1 place, 2 remove, 4 repair) on `plot`? Each
  has a permission of its own; placing a plug over another destroys that one, so it asks for both. The foundation is
  the ground the warplot stands on: nobody changes it, `:gm` neither. `:ok` or `{:error, result}`.
  """
  @spec may_plug(relation() | :gm, map(), non_neg_integer()) :: :ok | {:error, non_neg_integer()}
  def may_plug(relation, plot, operation) do
    {foundation_plot, _plug} = Data.foundation()

    cond do
      plot.index == foundation_plot and operation in [@place, @remove] ->
        {:error, @invalid_plug}

      relation == :gm ->
        :ok

      not permitted?(relation, operation) ->
        {:error, @no_permission}

      operation == @place and plot.plug_item_id > 0 and not permitted?(relation, @remove) ->
        {:error, @no_permission}

      true ->
        :ok
    end
  end

  defp permitted?(relation, operation) do
    case @operations do
      %{^operation => permission} -> may?(relation, permission)
      _ -> false
    end
  end

  # War Coins of a battle, in the words of the game's own announcement: "both Warparties will now receive 180 War Coins
  # and the winning Warparty will receive a bonus amount of 60", and "12 War Coins for each plug event completed during
  # the match", read here as a plug destroyed (docs/research/2026-12-25-warplots.md).
  @battle_coins 180
  @victory_coins 60
  @plug_coins 12

  @doc "The War Coins each team's warparty gets for a battle; `destroyed` is the plugs each team destroyed."
  @spec spoils(0..1 | :draw, %{(0..1) => non_neg_integer()}) :: %{(0..1) => non_neg_integer()}
  def spoils(winner, destroyed) do
    Map.new([0, 1], fn team ->
      {team,
       @battle_coins + if(team == winner, do: @victory_coins, else: 0) +
         @plug_coins * Map.get(destroyed, team, 0)}
    end)
  end

  @doc """
  The War Coins among a plug's cost slots (`Housing.Plugs.cost/1`) and the other slots: `{coins, slots}`. The warparty
  pays the coins, the member who places the plug the rest (a kit, an item from their bags).
  """
  @spec war_coins([map()]) :: {non_neg_integer(), [map()]}
  def war_coins(slots) do
    {coins, others} = Enum.split_with(slots, &(&1.kind == :war_coins))
    {coins |> Enum.map(& &1.requirement) |> Enum.sum(), others}
  end
end
