defmodule BezgelorWorld.Progress.ModuleEvents do
  @moduledoc """
  Tells the server modules what a character's tracker sees (`BezgelorWorld.Progress.Tracker`): the events
  `player_login`, `character_level_up`, `quest_completed`, `zone_explored` and `reputation_changed` of `Bezgelor.Hooks`.
  Each costs one table read when no module listens.
  """

  alias Bezgelor.Hooks

  alias Bezgelor.Hooks.{
    CharacterLevelUp,
    PlayerLogin,
    QuestCompleted,
    ReputationChanged,
    ZoneExplored
  }

  alias BezgelorWorld.Lore.ZoneMap
  alias BezgelorWorld.Progress.Reputation

  @doc "The character stands in the world with a new client."
  @spec login(map()) :: :ok
  def login(engine) do
    tell(:player_login, fn ->
      [
        %PlayerLogin{
          character_id: engine.character_id,
          account_id: engine.character[:account_id],
          realm_id: realm(),
          name: engine.name,
          level: engine.character[:level]
        }
      ]
    end)
  end

  @doc "The tracker has handled the event `event` of the progress feed (`BezgelorWorld.Progress`)."
  @spec handled(map(), tuple()) :: :ok
  def handled(engine, {:quest_complete, quest_id}) do
    tell(:quest_completed, fn ->
      [
        %QuestCompleted{
          character_id: engine.character_id,
          realm_id: realm(),
          level: engine.character[:level],
          quest_id: quest_id
        }
      ]
    end)
  end

  def handled(_engine, _event), do: :ok

  @doc "What differs between the character's progression before and after: a level, a whole map, a reputation."
  @spec changed(map(), map()) :: :ok
  def changed(before, now) do
    level(before, now)
    if before.lore != now.lore, do: zones(before, now)
    if before.reputation != now.reputation, do: reputations(before, now)
    :ok
  end

  defp level(%{character: %{level: from}}, %{character: %{level: level}} = now)
       when is_integer(from) and is_integer(level) and level > from do
    tell(:character_level_up, fn ->
      [
        %CharacterLevelUp{
          character_id: now.character_id,
          realm_id: realm(),
          name: now.name,
          from: from,
          level: level
        }
      ]
    end)
  end

  defp level(_before, _now), do: :ok

  defp zones(%{lore: %{zone_map: before}}, %{lore: %{zone_map: map}} = now) do
    tell(:zone_explored, fn ->
      for {id, groups} <- map,
          groups != Map.get(before, id),
          ZoneMap.complete?(map, id),
          not ZoneMap.complete?(before, id) do
        %ZoneExplored{
          character_id: now.character_id,
          realm_id: realm(),
          level: now.character[:level],
          map_zone_id: id
        }
      end
    end)
  end

  defp reputations(before, now) do
    tell(:reputation_changed, fn ->
      for {faction_id, amount} <- now.reputation,
          Map.get(before.reputation, faction_id) != amount do
        old = Map.get(before.reputation, faction_id)

        %ReputationChanged{
          character_id: now.character_id,
          realm_id: realm(),
          faction_id: faction_id,
          amount: amount,
          standing: Reputation.level(amount),
          from: old && Reputation.level(old)
        }
      end
    end)
  end

  defp tell(hook, events) do
    if Hooks.event?(hook), do: Enum.each(events.(), &Hooks.emit(hook, &1))
    :ok
  end

  defp realm, do: BezgelorCore.Realm.id()
end
