defmodule BezgelorWorld.Social.Who do
  @moduledoc """
  /who (NexusForever's CharacterServer `WhoRequestHandler`, `QueryBuilder` and
  `QueryExpressionBuilder`).

  The client sends parameters in groups: the parameters of one group are
  ANDed, the groups are ORed (`Packets.World.Who`). Only online characters are
  searched, in character id order, at most `:who_max_results` (50) of them,
  and a player may ask 10 times per 60 seconds.

  | Parameter | Matches |
  |---|---|
  | Level (min, max) | min <= level < max (the client sends `max + 1` for `/who 10` and `/who 10-20`) |
  | Race, Class, Path, Faction | equal |
  | Zone | the WorldZone the player is in, or a zone that contains it |
  | Player | name contains the text (case-insensitive) |
  | Guild | guild name contains the text |
  | Combo | the first of race, path, class, zone that is set, else the name contains the search text (NexusForever) |

  A player's presence holds the subzone they stand in (Celestial Falls), but
  the client names a zone by a top-level WorldZone: its zone lookup for
  `zone <name>` and the search text only considers WorldZone rows without a
  parent zone (`FUN_140647340`). So a zone matches a player when it is the
  player's WorldZone or one of its parents (`parentZoneId`).

  Designed (NexusForever leaves both open): with no parameters the answer is
  the players in the asker's own top-level zone (NexusForever's comment on the
  message: "if no parameters are sent, send a who response for the current
  zone"); a truncated answer is `Partial`; players who set themselves
  invisible are not listed. The search text "Cassian" also finds the
  Cassians: they are race 1, Human, in the client's tables too, which has no
  race of that name to send.
  """

  alias BezgelorProtocol.Packets.World.Who, as: Packet
  alias BezgelorWorld.Social.{Config, Presence, RateLimit}

  # A Cassian is a Human of the Dominion.
  @human 1
  @dominion 166

  @ok 0
  @partial 1
  @under_cooldown 2

  @doc """
  Answer a /who from `asker` (a Presence record) with the parsed request
  (`%{parameters: [...], group_counts: [...]}`). Returns a `Who.Response`.
  """
  @spec query(map(), map(), [map()]) :: Packet.Response.t()
  def query(asker, request, online \\ nil) do
    if RateLimit.allow?({:who, asker.character_id}, {Config.get(:who_permit_limit), Config.get(:who_window_seconds)}) do
      online = online || Presence.all()
      groups = groups(request, asker)
      limit = Config.get(:who_max_results)

      matches =
        online
        |> Enum.reject(&(&1.presence == 3 and &1.character_id != asker.character_id))
        |> Enum.filter(&matches?(&1, groups))
        |> Enum.sort_by(& &1.character_id)

      %Packet.Response{
        players: matches |> Enum.take(limit) |> Enum.map(&player/1),
        result: if(length(matches) > limit, do: @partial, else: @ok)
      }
    else
      %Packet.Response{players: [], result: @under_cooldown}
    end
  end

  @doc """
  Split the request into groups of parameters. The group counts are the index
  where the next group starts; no parameters means "my zone".
  """
  @spec groups(map(), map()) :: [[tuple()]]
  def groups(%{parameters: [], group_counts: _}, asker),
    do: [[{:zone, List.last(zone_chain(asker.world_zone_id)) || asker.world_zone_id}]]

  def groups(%{parameters: parameters, group_counts: counts}, _asker) do
    {groups, offset} =
      Enum.reduce(counts, {[], 0}, fn count, {groups, offset} ->
        {groups ++ [Enum.slice(parameters, offset, max(count - offset, 0))], max(count, offset)}
      end)

    groups ++ [Enum.drop(parameters, offset)]
  end

  @doc "Does the player match any group (every parameter of the group)?"
  @spec matches?(map(), [[tuple()]]) :: boolean()
  def matches?(record, groups) do
    Enum.any?(groups, fn group -> Enum.all?(group, &parameter?(record, &1)) end)
  end

  defp parameter?(r, {:level, min, max}), do: r.level >= min and r.level < max
  defp parameter?(r, {:race, race}), do: r.race == race
  defp parameter?(r, {:class, class}), do: r.class == class
  defp parameter?(r, {:path, path}), do: r.path == path
  defp parameter?(r, {:faction, faction}), do: r.faction == faction
  defp parameter?(r, {:zone, zone}), do: in_zone?(r, zone)
  defp parameter?(r, {:player, text}), do: contains?(r.name, BezgelorDb.BotNames.bare(text))
  defp parameter?(r, {:guild, text}), do: contains?(r[:guild_name] || "", text)

  defp parameter?(r, {:combo, %{race: race}}) when race != 0, do: r.race == race
  defp parameter?(r, {:combo, %{path: path}}) when path != 4, do: r.path == path
  defp parameter?(r, {:combo, %{class: class}}) when class != 0, do: r.class == class
  defp parameter?(r, {:combo, %{zone: zone}}) when zone != 0, do: in_zone?(r, zone)

  defp parameter?(r, {:combo, %{text: text}}),
    do: contains?(r.name, BezgelorDb.BotNames.bare(text)) or (cassians?(text) and cassian?(r))

  defp cassians?(text), do: String.downcase(String.trim(text)) in ["cassian", "cassians"]
  defp cassian?(r), do: r.race == @human and r.faction == @dominion

  defp in_zone?(r, zone), do: zone in zone_chain(r.world_zone_id)

  # The WorldZone and the zones it is in, the zone itself first; without the
  # zone table, the zone alone.
  defp zone_chain(zone_id), do: zone_chain(zone_id, [], 0)

  defp zone_chain(id, acc, depth) when not is_integer(id) or id <= 0 or depth > 12,
    do: Enum.reverse(acc)

  defp zone_chain(id, acc, depth) do
    case BezgelorData.get_zone(id) do
      {:ok, zone} -> zone_chain(Map.get(zone, :parent_zone_id), [id | acc], depth + 1)
      :error -> Enum.reverse([id | acc])
    end
  end

  defp contains?(name, text), do: String.contains?(String.downcase(name), String.downcase(text))

  defp player(r) do
    %{
      name: r.name,
      realm: "",
      level: r.level,
      race: r.race,
      class: r.class,
      sex: r.sex,
      faction: r.faction,
      path: r.path,
      zone: r.world_zone_id
    }
  end
end
