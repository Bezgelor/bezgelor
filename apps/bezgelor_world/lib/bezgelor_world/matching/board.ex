defmodule BezgelorWorld.Matching.Board do
  @moduledoc """
  What an addon may show of the group finder's queue: how many players wait for each map, by role,
  and for how long. The client only knows its own request, so an addon has to ask the server.

  **Counts only.** No name, character id, class, level or faction leaves the server: a player who
  queues did not agree to be listed. The counts cover dungeons, adventures and expeditions; small numbers
  are left out, so the counts describe the queue and not single players.

  An addon asks over a Global ICComm channel named `channel_name/0`
  (`BezgelorWorld.Handler.FieldKitHandler`), with the Field Kit's JSON protocol
  (`BezgelorWorld.FieldKit.Protocol`) and one op:

      {"v": 1, "id": 7, "op": "queue.status"}
      {"v": 1, "re": 7, "ok": true, "lines": [], "data": {"players": 8, "maps": [
        {"map": 10, "world": 382, "name": "Stormtalon's Lair", "type": 1, "veteran": false,
         "players": 7, "missing": ["healer"], "tank": 3, "healer": 0, "dps": 7,
         "offers": {"dps": 4, "tank+dps": 3}, "waited": 120},
        {"map": 12, "world": 1271, "name": "Sanctuary of the Swordmaiden", "type": 1, "veteran": false,
         "players": 2, "waited": 60}]}}

  A row with 3 to 5 players often has `missing` and no role counts: `"players": 4, "missing": ["tank"]`.

    * `players` (top level) counts each player once, however many maps they wait for.
    * A row counts the players who would take that map. A player who picked several maps, or the
      random queue, is in the row of each, so the rows add up to more than the total.
    * `offers` counts the players by the roles they offer together, each player once: `"tank+dps": 3` is
      three players who would each take either.
    * `tank`, `healer` and `dps` count who offers the role; a player who offers two is in both.
    * These four are in a row together or not at all. A row has them when every number in `offers` is at
      least 3 (`least_counted/0`): a role is then 0 or at least that many. One smaller number leaves out all
      four, because the others and the row's `players` would give it away. An add-on can show
      `row.tank or "few"`.
    * `missing` lists the roles nobody in the row offers yet, in the order tank, healer, dps, without a number.
      It is there from 3 players on (`least_counted/0`), also when the role counts are left out; an empty list
      says that somebody offers each role. With one or two players the row has only `players` and `waited`.
    * Role counts and `missing` are always left out where the match type has no roles (expeditions).
    * `waited` is the longest wait in seconds, to the nearest whole minute; `type` the match type's number
      (`Matching.Rules`).

  Not counted: battlegrounds, arenas and warplots (`Rules.pvp?/1`), and a request that asks not to find
  others (the "Don't find others" box), because nobody can join it.

  Everybody who asks within `shared_ms/0` gets the same answer (`shared/3`), so a change in the queue shows up to
  that much later.
  """

  import Bitwise, only: [&&&: 2, |||: 2]

  alias BezgelorWorld.FieldKit.Protocol
  alias BezgelorWorld.Matching.{Manager, Roles, Rules}

  @channel_name "BezgelorLFG"
  # "LF" in the top bytes, as the Field Kit's ids carry "FK". One id for everybody: an answer goes to
  # the connection that asked, so the id tells nobody apart, and nothing is kept per player.
  @channel_id 0x4C46_0000_0000_0001

  # The smallest number of players a role count may stand for, and the fewest in a row that says which roles
  # nobody offers (our choice).
  @least_counted 3
  # How long one computed answer is given to everybody who asks (our choice).
  @shared_ms 5_000
  @minute_ms 60_000

  @doc "The ICComm channel an addon joins to ask."
  @spec channel_name() :: String.t()
  def channel_name, do: @channel_name

  @doc "The channel's id."
  @spec channel_id() :: pos_integer()
  def channel_id, do: @channel_id

  @doc "The smallest number of players a role count may stand for, and the fewest in a row with `missing`."
  @spec least_counted() :: pos_integer()
  def least_counted, do: @least_counted

  @doc "How long one computed answer is given to everybody who asks, in ms."
  @spec shared_ms() :: pos_integer()
  def shared_ms, do: @shared_ms

  @doc "The answer (JSON) to one message on the channel."
  @spec answer(binary()) :: binary()
  def answer(text) do
    case Protocol.decode(text) do
      {:ok, %{op: "queue.status", id: id}} ->
        case Manager.board() do
          %{players: _} = board -> Protocol.ok(id, board)
          {:error, _} -> Protocol.error(id, "failed", "The group finder is not running.")
        end

      {:ok, %{op: op, id: id}} ->
        Protocol.error(id, "unknown_op", "This channel does not know #{inspect(op)}.", %{
          ops: ["queue.status"]
        })

      {:error, id, code, message, extra} ->
        Protocol.error(id, code, message, extra)
    end
  end

  @typedoc "An answer and when it was computed (monotonic ms); nil before the first."
  @type shared :: {integer(), map()} | nil

  @doc """
  The counts at `now`, shared: the last answer while it is younger than `shared_ms/0`, else a new one
  (`summary/2`). The caller keeps what comes back for the next question.
  """
  @spec shared(shared(), BezgelorWorld.Matching.Core.t(), integer()) :: {integer(), map()}
  def shared({at, _board} = last, _core, now) when now - at < @shared_ms, do: last
  def shared(_last, core, now), do: {now, summary(core, now)}

  @doc "The counts of a `Matching.Core` state at `now` (its monotonic ms)."
  @spec summary(BezgelorWorld.Matching.Core.t(), integer()) :: map()
  def summary(core, now) do
    entries =
      for {_id, e} <- core.entries, not e.solo_match?, not Rules.pvp?(e.match_type), do: e

    rows =
      for(e <- entries, map_id <- Enum.uniq(e.map_ids), do: {map_id, e})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.flat_map(fn {map_id, entries} ->
        case core.opts.map.(map_id) do
          nil -> []
          map -> [row(map, entries, now)]
        end
      end)
      |> Enum.sort_by(&{&1.type, &1.map})

    %{
      players: entries |> Enum.flat_map(& &1.members) |> Enum.uniq_by(& &1.cid) |> length(),
      maps: rows
    }
  end

  # A player has at most one request per match type, and a map is of one type: nobody is in a row twice.
  defp row(map, entries, now) do
    members = Enum.flat_map(entries, & &1.members)
    oldest = entries |> Enum.map(& &1.queued_at) |> Enum.min()

    row = %{
      map: map.id,
      world: map.world_id,
      name: map.name,
      type: map.match_type,
      veteran: map.veteran?,
      players: length(members),
      waited: whole_minutes(max(now - oldest, 0))
    }

    if Rules.composition_enforced?(map.match_type),
      do: row |> Map.merge(role_counts(members)) |> Map.merge(missing_roles(members)),
      else: row
  end

  # The roles nobody offers, yes or no and never a number, once enough players wait.
  defp missing_roles(members) when length(members) >= @least_counted do
    offered = Enum.reduce(members, 0, &(&1.roles ||| &2))
    %{missing: Roles.names(Roles.all()) -- Roles.names(offered)}
  end

  defp missing_roles(_members), do: %{}

  # All the role counts of a row, or none. `offers` puts each player in one group, and every other number is a sum
  # of its groups: with no group below the least, no smaller number is there to be read or worked out.
  defp role_counts(members) do
    offers = Enum.frequencies_by(members, &(&1.roles |> Roles.names() |> Enum.join("+")))

    if Enum.all?(offers, fn {_roles, players} -> players >= @least_counted end) do
      %{
        tank: offering(members, Roles.tank()),
        healer: offering(members, Roles.healer()),
        dps: offering(members, Roles.dps()),
        offers: offers
      }
    else
      %{}
    end
  end

  # Seconds, to the nearest whole minute.
  defp whole_minutes(ms), do: div(ms + div(@minute_ms, 2), @minute_ms) * 60

  defp offering(members, role), do: Enum.count(members, &((&1.roles &&& role) != 0))
end
