defmodule BezgelorWorld.Tutorial.Admin do
  @moduledoc """
  The New Player Experience for the admin portal: a character's progress
  through the tutorial chain, and the GM actions **skip** (to the Veteran start
  of its race, level 3, the faction's tutorial quests completed so the starting
  zone's "Welcome to ..." follows, and the last one's rucksack) and **reset** (the tutorial quests of both
  factions forgotten, back to the cryo bay; experience and level kept).

  Both act on the stored character: an online character is kicked first (its
  logout would otherwise write its position and quests over ours), then
  changed. The portal audits them (`character.npe_skip`, `character.npe_reset`).
  """

  alias BezgelorCore.Zone
  alias BezgelorData.Store
  alias BezgelorDb.{Characters, Inventory, Quests}
  alias BezgelorWorld.{Services, Tutorial}
  alias BezgelorWorld.Quest.Info

  require Logger

  @npe_world 3460
  @steps [:navigate_1, :navigate_2, :meet_guide, :combat, :housing, :store, :circuits, :construct, :voyage]
  @veteran_xp 1710
  # Protostar's Revolutionary Rucksack 1 to 10: each holds the next. The tutorial's last quest hands out the first, and a
  # Veteran starts with it.
  @rucksacks 80_875..80_884
  @offline_wait_ms 5_000

  @doc "The tutorial steps in order (roles of the spec)."
  def steps, do: @steps

  @doc """
  A character's tutorial progress: `%{faction, in_tutorial?, steps: [%{role,
  quest_id, title, state, done, total}], current, finished?}` (`state`: nil,
  :accepted, :achieved, :completed).
  """
  @spec progress(map()) :: map()
  def progress(character) do
    spec = Tutorial.spec(@npe_world)
    faction = Tutorial.faction_key(character.faction_id)
    quests = quest_states(character.id)

    steps =
      for role <- @steps, id = spec && spec.factions[faction].quests[role], is_integer(id) do
        {state, objectives} = Map.get(quests, id, {nil, []})
        total = objective_count(id)
        done = if state == :completed, do: total, else: objectives_done(id, objectives)
        %{role: role, quest_id: id, title: title(id), state: state, done: done, total: total}
      end

    %{
      faction: faction,
      in_tutorial?: character.world_id == @npe_world,
      online?: Services.online?(character.id),
      steps: steps,
      current: Enum.find(steps, &(&1.state != :completed)),
      finished?: steps != [] and Enum.all?(steps, &(&1.state == :completed))
    }
  end

  @doc "Skip the tutorial: the race's Veteran start, level 3, the faction's tutorial quests completed."
  @spec skip(integer()) :: {:ok, map()} | {:error, term()}
  def skip(character_id) do
    with {:ok, character} <- offline(character_id) do
      spec = Tutorial.spec(@npe_world)
      faction = Tutorial.faction_key(character.faction_id)
      done = MapSet.new(for h <- Quests.get_history(character.id), do: h.quest_id)

      completed =
        for {_role, id} <- spec.factions[faction].quests, not MapSet.member?(done, id) do
          {:ok, _} = Quests.complete_quest(character.id, id)
          id
        end

      if spec.factions[faction].quests.voyage in completed, do: add_rucksack(character)

      location = Zone.veteran_start(character.faction_id, character.race)
      {:ok, character} = move(character, location)

      if (character.total_xp || 0) < @veteran_xp,
        do: Characters.set_experience(character.id, @veteran_xp, max(character.level || 1, 3), character.rest_bonus_xp || 0)

      Logger.info("[Tutorial] #{character.name}: skipped (#{length(completed)} quests completed, world #{location.world_id})")
      :telemetry.execute([:bezgelor, :tutorial, :skip], %{count: 1}, %{character_id: character.id})
      {:ok, %{world_id: location.world_id, completed: length(completed)}}
    end
  end

  @doc "Reset the tutorial: both factions' tutorial quests forgotten, back to the cryo bay."
  @spec reset(integer()) :: {:ok, map()} | {:error, term()}
  def reset(character_id) do
    with {:ok, character} <- offline(character_id) do
      spec = Tutorial.spec(@npe_world)
      ids = for {_k, f} <- spec.factions, {_role, id} <- f.quests, do: id
      {:ok, removed} = Quests.forget_quests(character.id, ids)
      {:ok, _} = move(character, Zone.novice_start())

      Logger.info("[Tutorial] #{character.name}: reset (#{removed} quest rows forgotten)")
      :telemetry.execute([:bezgelor, :tutorial, :reset], %{count: 1}, %{character_id: character.id})
      {:ok, %{removed: removed}}
    end
  end

  # -- helpers ------------------------------------------------------------------------

  # The last quest's reward, for a character that has none of the rucksacks yet.
  defp add_rucksack(character) do
    held = MapSet.new(Inventory.get_items(character.id), & &1.item_id)

    if Enum.all?(@rucksacks, &(&1 not in held)) do
      with {:error, reason} <- Inventory.add_item(character.id, @rucksacks.first, 1),
           do: Logger.warning("[Tutorial] #{character.name}: no rucksack (#{inspect(reason)})")
    end
  end

  # The character, offline: kicked first when online, then waited for.
  defp offline(character_id) do
    if Services.online?(character_id) do
      BezgelorWorld.Portal.kick_player_by_character(character_id, "Your tutorial is being changed by a GM")
      wait_offline(character_id, @offline_wait_ms)
    end

    # What its logout has queued (quests, its place) is written before anything is changed.
    written = BezgelorDb.WriteBehind.flush(character_id)

    cond do
      Services.online?(character_id) -> {:error, :still_online}
      written != :ok -> {:error, :not_written}
      character = Characters.get_character(character_id) -> {:ok, character}
      true -> {:error, :not_found}
    end
  end

  defp wait_offline(_character_id, left) when left <= 0, do: :ok

  defp wait_offline(character_id, left) do
    if Services.online?(character_id) do
      Process.sleep(100)
      wait_offline(character_id, left - 100)
    else
      # Its logout writes the character; let it finish.
      Process.sleep(200)
    end
  end

  defp move(character, %{world_id: w, zone_id: z, position: {x, y, zz}, rotation: {rx, ry, rz}}) do
    Characters.update_position(character, %{
      world_id: w,
      world_zone_id: z,
      location_x: x,
      location_y: y,
      location_z: zz,
      rotation_x: rx,
      rotation_y: ry,
      rotation_z: rz
    })
  end

  defp quest_states(character_id) do
    active =
      for q <- Quests.get_active_quests(character_id), into: %{} do
        objectives = (q.progress || %{})["objectives"] || []
        {q.quest_id, {state_name(q.state), objectives |> Enum.sort_by(& &1["index"]) |> Enum.map(&(&1["current"] || 0))}}
      end

    history = for h <- Quests.get_history(character_id), into: %{}, do: {h.quest_id, {:completed, []}}
    Map.merge(active, history)
  end

  defp state_name(:accepted), do: :accepted
  defp state_name(:complete), do: :achieved
  defp state_name(:completed), do: :achieved
  defp state_name(other), do: other

  defp objective_count(quest_id) do
    case Info.get(quest_id) do
      {:ok, info} -> length(info.objectives)
      _ -> 0
    end
  end

  defp objectives_done(quest_id, progress) do
    case Info.get(quest_id) do
      {:ok, info} ->
        info.objectives
        |> Enum.with_index()
        |> Enum.count(fn {o, i} -> Enum.at(progress, i, 0) >= Info.max_progress(o) end)

      _ ->
        0
    end
  end

  defp title(quest_id) do
    with {:ok, q} <- Store.get_quest(quest_id),
         id when is_integer(id) <- Map.get(q, :localizedTextIdTitle) || Map.get(q, "localizedTextIdTitle"),
         {:ok, text} <- BezgelorData.get_text(id) do
      text
    else
      _ -> "Quest #{quest_id}"
    end
  end
end
