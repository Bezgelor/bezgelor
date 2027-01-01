defmodule BezgelorWorld.Zone.XpFacts do
  @moduledoc """
  What only the zone knows about experience a player is about to get, for the server modules on the hook `xp_award`
  (`Bezgelor.Hooks.XpAward`): the kind of place, and who is near.

  Every award is granted by `BezgelorWorld.Zone.PlayerQuests` from the player alone. The zone puts the facts on the
  player (`:xp_facts`) before it changes their quests or experience and takes them off again after (`drop/1`), so they
  are never stored with the player. With no module on the hook nothing is put on at all.
  """

  alias Bezgelor.Hooks
  alias Bezgelor.Hooks.XpAward
  alias BezgelorCore.Entity
  alias BezgelorWorld.{Death, LevelScaling}

  # "Near" is 100 m, the reach of a group's shared kill experience (specification of the rulesets, 3.2).
  @near 100.0

  @reason_gm 1
  @reason_kill 2
  @reason_quest 3
  # Public events, and the matches of the group finder and the battlegrounds.
  @reason_event 17

  @doc """
  `info` with the facts of player `guid`. `:lazy` works out who is near when a module asks, in the zone's own process;
  `:now` does so at once, for a hand-in that is carried out by the character's writer and must not take the zone along.
  """
  @spec put(map(), map(), non_neg_integer(), :lazy | :now) :: map()
  def put(info, state, guid, near \\ :lazy) do
    if Hooks.any?(:xp_award) do
      Map.put(info, :xp_facts, %{
        place: Death.place(state.zone_id),
        near: near(near, state, guid),
        source: nil
      })
    else
      info
    end
  end

  defp near(:lazy, state, guid), do: fn -> near(state, guid) end

  defp near(:now, state, guid) do
    ids = near(state, guid)
    fn -> ids end
  end

  @doc "The living characters within 100 m of player `guid` in this zone instance, without the player."
  @spec near(map(), non_neg_integer()) :: [integer()]
  def near(state, guid) do
    case state.entities[guid] do
      %Entity{position: {_, _, _} = from} ->
        # Who has died is a ghost after release, with health again.
        for {other, %{character: %{id: id}} = info} <- state.player_info,
            other != guid and is_integer(id) and info[:ghost] == nil,
            %Entity{position: {_, _, _} = to, health: health} when health > 0 <- [
              state.entities[other]
            ],
            distance(from, to) <= @near,
            do: id

      _ ->
        []
    end
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  @doc "Name the source of what is paid next (`:match`), where the client's reason does not tell."
  @spec source(map(), XpAward.source()) :: map()
  def source(%{xp_facts: facts} = info, source), do: %{info | xp_facts: %{facts | source: source}}
  def source(info, _source), do: info

  @doc "`info` without the facts."
  @spec drop(map()) :: map()
  def drop(info), do: Map.delete(info, :xp_facts)

  @doc "The award the modules are asked about. `creature`: `:creature_id` and `:creature_level` of a kill."
  @spec award(map(), non_neg_integer(), non_neg_integer(), map()) :: XpAward.t()
  def award(info, amount, reason, creature) do
    facts = Map.get(info, :xp_facts) || %{}
    character = info.character
    level = Map.get(character, :level)

    XpAward.new(amount, reason,
      character_id: Map.get(character, :id),
      level: level,
      level_adjusted: is_integer(level) and LevelScaling.level(info) != level,
      realm_id: BezgelorCore.Realm.id(),
      source: facts[:source] || source_of(reason, facts[:place]),
      creature_id: creature[:creature_id],
      creature_level: creature[:creature_level],
      place: facts[:place],
      near: facts[:near]
    )
  end

  # The source of an ExpReason. What a battleground pays has the reason of a public event.
  defp source_of(@reason_gm, _place), do: :gm
  defp source_of(@reason_kill, _place), do: :kill
  defp source_of(@reason_quest, _place), do: :quest
  defp source_of(@reason_event, :pvp), do: :match
  defp source_of(@reason_event, _place), do: :event
  defp source_of(_reason, _place), do: :other
end
