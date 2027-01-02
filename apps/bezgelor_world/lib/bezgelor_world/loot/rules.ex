defmodule BezgelorWorld.Loot.Rules do
  @moduledoc """
  Who may take a drop (pure). NexusForever stores a group's loot rules
  (ClientGroupLootRulesChange) but applies none; the rules below follow the
  client's own vocabulary (GroupLib LootRule: FreeForAll 0, RoundRobin 1,
  NeedBeforeGreed 2, Master 3; LootThreshold = ItemQuality) and its loot UI
  (NeedVsGreed, MasterLoot, LootConfirm).

  A drop belongs to a **party**: a player alone, or the members of one group
  near the corpse. Within a group:

    * items below the threshold quality use `loot_rule`, items at or above it
      `loot_rule_threshold`;
    * **credits** are free for all and split evenly between the members near
      whoever picks them up;
    * **free for all**: anyone in the party;
    * **round robin**: the next member in turn has it alone for
      `round_robin_ffa_after_ms`, then anyone. The turn is the member's whose
      last one is longest ago (one who had none comes first, and who starts is
      drawn), so the drops are
      even by count, and who was away for some kills neither leaves a gap nor
      is owed more than the next turn;
    * **need before greed**: everyone rolls (Need, Greed or Pass) within
      `roll_time_ms`; need beats greed, then the higher roll (1-100); a tie is
      decided by a further draw; a missed roll is a pass; if all pass, the
      item is free for all;
    * **master**: only the master looter (the group leader) can assign it, to
      a member near the corpse; after `master_ffa_after_ms`, or if the master
      leaves, anyone;
    * a party of **one** (the group's others are elsewhere, or dead) has nobody
      to roll against and nobody to assign to: need before greed and master are
      free for all then;
    * **personal** (no rule of the group's): its owner alone, for as long as it
      lies there.

  Need is allowed when the roller can use the item: by class, as the client's
  `GameLib.IsNeedRollAllowed` asks (FUN_14070cce0: the item's proficiency
  against the player's), and by the faction an item asks for; otherwise a Need
  counts as Greed.
  """

  @rules %{0 => :ffa, 1 => :round_robin, 2 => :need_before_greed, 3 => :master}

  @type rule ::
          :ffa | :round_robin | :need_before_greed | :master | {:personal, non_neg_integer()}
  @type settings :: %{
          loot_rule: 0..3,
          loot_rule_threshold: 0..3,
          loot_threshold: 1..7,
          leader: integer() | nil
        }

  @doc "GroupLib.LootRule id -> rule."
  def rule_name(id), do: Map.get(@rules, id, :ffa)

  @doc """
  The rule for a drop of `quality` (`:cash` for credits) given the party's
  group settings (nil for a solo player).
  """
  @spec rule_for(:cash | non_neg_integer(), settings() | nil) :: rule()
  def rule_for(:cash, _settings), do: :ffa
  def rule_for(_quality, nil), do: :ffa

  def rule_for(quality, settings) do
    if quality >= Map.get(settings, :loot_threshold, 3),
      do: rule_name(Map.get(settings, :loot_rule_threshold, 2)),
      else: rule_name(Map.get(settings, :loot_rule, 1))
  end

  @doc """
  The initial state of a drop for `members` (the party's guids, ordered):
  `%{rule, can_loot (MapSet), state (:open | :rolling | :master), master,
  rolls, ffa_at, owned_by}` (`owned_by`: the player a personal drop belongs
  to, else nil), and the round robin's turns after it: who had one, the
  latest first (`opts.round_robin`, none yet when it is missing). `opts.rand`
  draws between the members who had none (`:rand.uniform/0` when it is missing).
  """
  @spec open(rule(), [non_neg_integer()], map()) :: {map(), [non_neg_integer()]}
  def open(rule, members, opts) do
    now = Map.fetch!(opts, :now)
    # (a zone that ran before the turns were a list has a number here: no member's guid)
    turns = opts |> Map.get(:round_robin, []) |> List.wrap()
    rule = if match?([_], members) and rule in [:need_before_greed, :master], do: :ffa, else: rule
    base = %{rule: rule, master: nil, rolls: %{}, roll_deadline: nil, ffa_at: nil, owned_by: nil}

    case rule do
      :ffa ->
        {Map.merge(base, %{can_loot: MapSet.new(members), state: :open}), turns}

      {:personal, guid} ->
        {Map.merge(base, %{can_loot: MapSet.new([guid]), state: :open, owned_by: guid}), turns}

      :round_robin ->
        owner = next_in_turn(members, turns, Map.get(opts, :rand, &:rand.uniform/0))

        {Map.merge(base, %{
           can_loot: MapSet.new(List.wrap(owner)),
           state: :open,
           ffa_at: now + Map.fetch!(opts, :round_robin_ffa_after_ms)
         }), [owner | List.delete(turns, owner)]}

      :need_before_greed ->
        {Map.merge(base, %{
           can_loot: MapSet.new(),
           state: :rolling,
           roll_deadline: now + Map.fetch!(opts, :roll_time_ms),
           rollers: MapSet.new(members)
         }), turns}

      :master ->
        master = Map.get(opts, :master)

        if master in members do
          {Map.merge(base, %{
             can_loot: MapSet.new(),
             state: :master,
             master: master,
             ffa_at: now + Map.fetch!(opts, :master_ffa_after_ms)
           }), turns}
        else
          {Map.merge(base, %{can_loot: MapSet.new(members), state: :open}), turns}
        end
    end
  end

  # A member without a turn yet (drawn when there are several), else the one whose last turn is longest ago.
  defp next_in_turn(members, turns, rand) do
    case Enum.reject(members, &(&1 in turns)) do
      [] -> turns |> Enum.reverse() |> Enum.find(&(&1 in members))
      new -> Enum.at(new, min(trunc(rand.() * length(new)), length(new) - 1))
    end
  end

  @doc """
  A roll choice. `action` is `:need | :greed | :pass`; `need_allowed?` turns a
  Need into a Greed when false. Returns `{:ok, entry, action_taken}` or
  `{:error, reason}`.
  """
  @spec choose(map(), non_neg_integer(), :need | :greed | :pass, boolean(), (-> float())) ::
          {:ok, map(), atom()} | {:error, atom()}
  def choose(%{state: :rolling} = entry, guid, action, need_allowed?, rand) do
    cond do
      not MapSet.member?(entry.rollers, guid) ->
        {:error, :not_a_roller}

      Map.has_key?(entry.rolls, guid) ->
        {:error, :already_rolled}

      true ->
        action = if action == :need and not need_allowed?, do: :greed, else: action
        value = if action == :pass, do: 0, else: 1 + min(trunc(rand.() * 100), 99)
        {:ok, %{entry | rolls: Map.put(entry.rolls, guid, {action, value})}, action}
    end
  end

  def choose(_entry, _guid, _action, _need_allowed?, _rand), do: {:error, :not_rolling}

  @doc "Has every roller chosen?"
  @spec rolls_complete?(map()) :: boolean()
  def rolls_complete?(%{state: :rolling} = e),
    do: Enum.all?(e.rollers, &Map.has_key?(e.rolls, &1))

  def rolls_complete?(_entry), do: false

  @doc "A roller left: a roll they have not made is a pass; one they have made stands."
  @spec remove_roller(map(), non_neg_integer()) :: map()
  def remove_roller(%{state: :rolling} = e, guid) do
    if MapSet.member?(e.rollers, guid) and not Map.has_key?(e.rolls, guid),
      do: %{e | rolls: Map.put(e.rolls, guid, {:pass, 0})},
      else: e
  end

  def remove_roller(entry, _guid), do: entry

  @doc """
  Decide a roll (all chosen or time up; missing rolls are passes):
  `{winner_guid | nil, [{guid, action, value}]}` - need beats greed, then the
  higher value; ties by a draw. `nil` when everyone passed.
  """
  @spec decide(map(), (-> float())) ::
          {non_neg_integer() | nil, [{non_neg_integer(), atom(), non_neg_integer()}]}
  def decide(%{rollers: rollers, rolls: rolls}, rand) do
    all =
      for guid <- Enum.sort(rollers) do
        {action, value} = Map.get(rolls, guid, {:pass, 0})
        {guid, action, value}
      end

    contenders =
      case Enum.filter(all, &(elem(&1, 1) == :need)) do
        [] -> Enum.filter(all, &(elem(&1, 1) == :greed))
        needs -> needs
      end

    winner =
      case contenders do
        [] ->
          nil

        _ ->
          top = contenders |> Enum.map(&elem(&1, 2)) |> Enum.max()
          tied = Enum.filter(contenders, &(elem(&1, 2) == top))
          tied |> Enum.at(min(trunc(rand.() * length(tied)), length(tied) - 1)) |> elem(0)
      end

    {winner, all}
  end
end
