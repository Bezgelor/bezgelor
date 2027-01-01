defmodule BezgelorWorld.Zone.CreatureGreetings do
  @moduledoc """
  People notice a player who walks up to them: they turn, wave or nod, and turn back after a while. `Zone.Creatures` asks once a
  second (`step/4`) and plays it.

  Who (`mark/1`, once, when a zone has loaded its creatures): whoever gestures as people do while they talk
  (`BezgelorCore.AmbientEmotes.talks?/1`) and stands where they are, but talks with nobody (`Zone.CreatureTalks`), holds
  nothing in the hand, and by the name is no guard, soldier, judge, prisoner, or memorial. A vendor or a quest giver greets
  without turning. Nobody greets an enemy, or a player who could attack them (`Zone.Creatures`).

  When: the player comes within 5 m. Each person has one chance until the player has been more than 10 m away: one who
  stands there is not waved at again and again, nor is one who arrives beside them. A player is greeted every 20 s at most, by the
  same person every ten minutes at most, and a person greets once a minute at most. The players within 30 m are shown it; where
  more than five are, nobody greets.

  Ours, not recorded (docs/design/designed-values.md).
  """

  alias BezgelorCore.{AI, AmbientEmotes}
  alias BezgelorData.Names
  alias BezgelorWorld.Quest.Relations
  alias BezgelorWorld.Zone.{Creatures, CreatureTalks}

  @near 5.0
  @away 10.0
  @shown 30.0
  @crowd 5
  @player_ms 20_000
  @person_ms 60_000
  @again_ms 600_000
  @turned_ms 5_000

  @wave 124
  @nod 118
  @talk 75

  # Guards and soldiers; who sits in judgment; who is locked up; and what is no person.
  @on_duty ~r/guard|defender|soldier|trooper|sentr(y|ies)|sentinel|watch(man|men|er)\b|legionnaire|marine|patrol|warden|enforcer|protector\b|rifleman|marksman|gunner|grenadier|basher|slasher|saboteur|\brecruit\b|captain|commander|sergeant|corporal|\bmajor\b|\bjudge\b|\bjustice\b|inmate|memorial|hologram/i

  @typedoc """
  Kept with the zone's creatures: who greets, by squares of 10 m; and of each player whom they are near and need not be greeted
  by (`had`), who greeted them when (`met`), and from when on they may be greeted again (`next`).
  """
  @type t :: %{
          people: %{{integer(), integer()} => [non_neg_integer()]},
          players: %{term() => %{had: MapSet.t(), met: map(), next: integer()}},
          turned: %{non_neg_integer() => {integer(), map()}}
        }

  @doc "How far a greeting is shown, in metres."
  def shown, do: @shown

  @doc "How long somebody stays turned to a player, in ms."
  def turned_ms, do: @turned_ms

  @doc "The zone's creatures with those who greet filed (`:greetings`). After `CreatureTalks.mark/1`."
  @spec mark(Creatures.t()) :: Creatures.t()
  def mark(%Creatures{} = cs) do
    people =
      for c <- Creatures.list(cs), greets?(c), reduce: %{} do
        people ->
          Map.update(people, cell(c.entity.position), [c.entity.guid], &[c.entity.guid | &1])
      end

    %{cs | greetings: %{people: people, players: %{}, turned: %{}}}
  end

  defp greets?(%{ai: %{state: :idle, patrol_enabled: false}} = c) do
    id = c.entity.creature_id
    entry = BezgelorData.AmbientEmotes.get(id)

    entry != nil and AmbientEmotes.talks?(entry) and gestures(entry) != nil and
      not Map.has_key?(c, :talk) and CreatureTalks.stays?(c) and not Creatures.weapon_out?(c) and
      not Regex.match?(@on_duty, Names.name(:creature, id))
  end

  defp greets?(_c), do: false

  @doc "What somebody with this entry greets with: a wave or a nod when their people make one, else a word; nil for none of them."
  @spec gestures(AmbientEmotes.entry()) :: AmbientEmotes.entry() | nil
  def gestures(%{emotes: emotes} = entry) do
    made = Enum.map(emotes, &elem(&1, 0))

    cond do
      kept = some(made, [{@wave, 2}, {@nod, 1}]) -> %{entry | emotes: kept}
      kept = some(made, [{@talk, 1}]) -> %{entry | emotes: kept}
      true -> nil
    end
  end

  defp some(made, wanted) do
    case Enum.filter(wanted, fn {emote, _weight} -> emote in made end) do
      [] -> nil
      kept -> kept
    end
  end

  @doc "Does this creature turn to who it greets? Vendors and quest givers stay as they stand."
  @spec turns?(map()) :: boolean()
  def turns?(c) do
    not Relations.service_creature?(c.entity.creature_id) and
      (Map.get(c, :spawn_def) || %{})[:vendor] != true
  end

  @doc "The yaw of a unit at `from` that looks at `to` (it faces atan2(dx, dz) = yaw + pi)."
  @spec yaw(tuple(), tuple()) :: float()
  def yaw({fx, _, fz}, {tx, _, tz}), do: :math.atan2(fx - tx, fz - tz)

  @doc """
  Who greets whom now: `{greetings, [{player, creature}]}`. `person` gives a creature by its guid, `able?` tells whether that
  one can greet that player at all (it stands there with nothing else to do, the two are no enemies, the player is shown it).
  """
  @spec step(t(), map(), {(term() -> map() | nil), (map(), term() -> boolean())}, integer()) ::
          {t(), [{term(), map()}]}
  def step(%{people: people, players: known} = greetings, players, {person, able?}, now) do
    {known, met} =
      players
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.reduce({Map.take(known, Map.keys(players)), []}, fn {guid, %{position: at}},
                                                                  {known, met} ->
        around =
          for id <- filed(people, at),
              c = person.(id),
              d = AI.distance(at, c.entity.position),
              d <= @away,
              do: {d, id, c}

        case known do
          %{^guid => player} ->
            taken = Enum.map(met, fn {_player, c} -> c.entity.guid end)
            {player, c} = one(player, around, {guid, taken, players, able?}, now)
            {Map.put(known, guid, player), if(c, do: [{guid, c} | met], else: met)}

          # Just arrived: whoever is there has seen them come.
          _ ->
            had = MapSet.new(around, &elem(&1, 1))
            {Map.put(known, guid, %{had: had, met: %{}, next: now}), met}
        end
      end)

    {%{greetings | players: known}, Enum.reverse(met)}
  end

  # One player's turn. Somebody whose gesture is not over yet keeps their chance.
  defp one(player, around, {guid, taken, players, able?}, now) do
    here = MapSet.new(around, &elem(&1, 1))
    had = MapSet.intersection(player.had, here)

    fresh =
      for {d, id, c} <- around,
          d <= @near and id not in had and not Map.has_key?(c, :emote_ends_at),
          do: {d, id, c}

    found =
      now >= player.next and
        fresh
        |> Enum.sort_by(fn {d, id, _c} -> {d, id} end)
        |> Enum.find(fn {_d, id, c} ->
          id not in taken and now - Map.get(player.met, id, now - @again_ms) >= @again_ms and
            now - Map.get(c, :greeted_at, now - @person_ms) >= @person_ms and
            not crowd?(c, players) and able?.(c, guid)
        end)

    player = %{player | had: MapSet.union(had, MapSet.new(fresh, &elem(&1, 1)))}

    case found do
      {_d, id, c} ->
        met =
          player.met |> Map.reject(fn {_, at} -> now - at >= @again_ms end) |> Map.put(id, now)

        {%{player | met: met, next: now + @player_ms}, c}

      _ ->
        {player, nil}
    end
  end

  defp crowd?(c, players) do
    Enum.count(players, fn {_guid, %{position: at}} ->
      AI.distance(at, c.entity.position) <= @shown
    end) > @crowd
  end

  defp filed(people, at) do
    {cx, cz} = cell(at)
    for dx <- -1..1, dz <- -1..1, id <- Map.get(people, {cx + dx, cz + dz}, []), do: id
  end

  defp cell({x, _y, z}), do: {floor(x / @away), floor(z / @away)}
end
