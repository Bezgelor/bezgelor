defmodule BezgelorProtocol.PathPackets do
  @moduledoc """
  A character's path log as the client is sent it on every map entry
  (NexusForever `PathManager.SendInitialPackets` -> ServerPathInitialise), and
  the path abilities it knows.

  Episodes and missions follow once the player is in its zone instance
  (`BezgelorWorld.Zone.PlayerPaths`): ServerPathInitialise makes the client
  start a fresh path manager, so they have to come after it.
  """

  alias BezgelorData.Paths, as: PathData
  alias BezgelorProtocol.Packets.World.ServerPathInitialise

  # Sent for a character that never changed path: activated long ago (the
  # client counts the change cooldown from now + this many days).
  @never_activated_days -365.0

  @doc "ServerPathInitialise for a character (from the database)."
  @spec initialise(map()) :: ServerPathInitialise.t()
  def initialise(character) do
    active = active_path(character)
    entries = entries(character, active)
    initialise(active, entries, Map.get(character, :path_activated_at))
  end

  @doc """
  ServerPathInitialise from path entries (`%{path => %{unlocked, total_xp}}`)
  and when the active path was last changed. `time_since_last_activate` is
  minus the days since then (NexusForever `GetCooldownTime`; the client turns
  it back into the activation time, `0x1401e82f0`).
  """
  @spec initialise(0..3, map(), DateTime.t() | nil, DateTime.t()) :: ServerPathInitialise.t()
  def initialise(active, entries, activated_at, now \\ DateTime.utc_now()) do
    %ServerPathInitialise{
      active_path: active,
      path_progress: for(path <- 0..3, do: get_in(entries, [path, :total_xp]) || 0),
      path_unlocked_mask:
        Enum.reduce(0..3, 0, fn path, mask ->
          if get_in(entries, [path, :unlocked]) || path == active,
            do: Bitwise.bor(mask, Bitwise.bsl(1, path)),
            else: mask
        end),
      time_since_last_activate: days_since(activated_at, now)
    }
  end

  defp days_since(nil, _now), do: @never_activated_days

  defp days_since(%DateTime{} = at, now),
    do: -max(DateTime.diff(now, at, :second), 0) / 86_400

  defp days_since(%NaiveDateTime{} = at, now),
    do: days_since(DateTime.from_naive!(at, "Etc/UTC"), now)

  @doc """
  Spell4 ids of the character's path abilities: the level reward spells of its
  active path up to the path's current level (NexusForever `GrantLevelUpReward`
  adds them to the spell book as the path levels up).
  """
  @spec ability_spells(map()) :: [non_neg_integer()]
  def ability_spells(character) do
    case active_level(character) do
      {path, level} -> PathData.ability_spells(path, level)
      nil -> []
    end
  end

  @doc "The tier of each of the character's path abilities, by Spell4Base id (`Paths.ability_tiers/2`)."
  @spec ability_tiers(map()) :: %{non_neg_integer() => pos_integer()}
  def ability_tiers(character) do
    case active_level(character) do
      {path, level} -> PathData.ability_tiers(path, level)
      nil -> %{}
    end
  end

  defp active_level(character) do
    active = active_path(character)

    case entries(character, active) do
      %{^active => %{total_xp: xp}} -> {active, PathData.level_for_xp(active, xp)}
      _ -> nil
    end
  end

  defp active_path(character) do
    case Map.get(character, :active_path) do
      path when path in 0..3 -> path
      _ -> 0
    end
  end

  # The four path entries (BezgelorDb.Paths), or none when the character isn't
  # stored (tests) or the database is unavailable.
  defp entries(%{id: id}, active) when is_integer(id) do
    BezgelorDb.Paths.entries(id, active)
  rescue
    _ -> %{}
  catch
    :exit, _ -> %{}
  end

  defp entries(_character, _active), do: %{}
end
