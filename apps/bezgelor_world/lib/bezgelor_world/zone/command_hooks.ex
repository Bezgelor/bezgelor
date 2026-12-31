defmodule BezgelorWorld.Zone.CommandHooks do
  @moduledoc """
  What the zone does for the chat commands every player can use (docs/design/player-commands.md):
  the `/c stuck` wait, and the snapshot `/c why` and `/c progress` read. The zone instance holds no logic
  of its own, like `BezgelorWorld.Zone.ServiceHooks`: one call per event.

  ## `/c stuck`

  The pure rules are `BezgelorWorld.Stuck`. Here lives the wait, in `state.stuck`
  (`guid => %{token, timer, from, bind, character_id}`):

    * `stuck_start/3` checks the rules, remembers where the player stands and sets a timer;
    * `moved/3` (a position change beyond the tolerance), `damaged/2` (a hit), `left/2` (the
      player left the zone), `cancel/3` (death, anything else) end the wait;
    * `stuck_fire/3` (the timer) checks again, finds the destination, hands the player to
      its connection as a `{:teleport_to, location}` (the ordinary teleport path), starts the
      cooldown and emits `player.unstuck`.

  A timer carries a token, so a cancelled wait whose message was already queued does nothing.

  ## The snapshot

  `snapshot/3` answers `/c why`, `/c progress` and `/c remember` in one call: where the player is, what
  they can see and target, their quest log and the unit the prerequisites are evaluated on.
  It reads the zone's state and changes nothing.
  """

  alias BezgelorCore.AI
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Stuck
  alias BezgelorWorld.Stuck.Cooldowns
  alias BezgelorWorld.Zone.{Creatures, TeleporterHooks}

  require Logger

  @quest_view_range 200.0

  # -- /c stuck: start -------------------------------------------------------------------------

  @doc """
  The player `guid` asked `/c stuck`. `req`: `bind` (the bind point's arrival location or nil) and
  `now` (tests). Returns `{reply, state}` with `reply` `{:ok, %{wait_ms: ms}}` or
  `{:error, reason}` (`BezgelorWorld.Stuck.check_start/1`, or `:not_in_world`).
  """
  @spec stuck_start(map(), non_neg_integer(), map()) :: {{:ok, map()} | {:error, term()}, map()}
  def stuck_start(state, guid, req) do
    with %{character: %{id: character_id}} = info <- state.player_info[guid],
         %{position: position} <- state.entities[guid] do
      check =
        Stuck.check_start(%{
          dead?: info[:ghost] != nil,
          waiting?: Map.has_key?(stucks(state), guid),
          in_combat?: MapSet.member?(state.players_in_combat, guid),
          world_id: state.zone_id,
          any_combat?: MapSet.size(state.players_in_combat) > 0,
          cooldown_left_ms: Cooldowns.left_ms(character_id)
        })

      case check do
        :ok ->
          wait = Stuck.wait_ms()
          token = make_ref()
          timer = Process.send_after(self(), {:stuck_fire, guid, token}, wait)

          entry = %{
            token: token,
            timer: timer,
            from: position,
            bind: req[:bind],
            character_id: character_id
          }

          Logger.info(
            "[Stuck] character #{character_id} asks to be moved from #{inspect(rounded(position))}; waiting #{wait} ms"
          )

          Bezgelor.Events.emit(:stuck_started, %{
            character_id: character_id,
            world_id: state.zone_id,
            zone_id: state.entities[guid].zone_id,
            wait_s: div(wait, 1000)
          })

          {{:ok, %{wait_ms: wait}}, put_stuck(state, Map.put(stucks(state), guid, entry))}

        {:error, reason} ->
          refused(character_id, state.zone_id, reason)
          {{:error, reason}, state}
      end
    else
      _ -> {{:error, :not_in_world}, state}
    end
  end

  defp refused(character_id, world_id, reason) do
    name = refusal_name(reason)
    Logger.warning("[Stuck] character #{character_id}: /c stuck refused (#{name})")

    Bezgelor.Events.emit(:stuck_refused, %{
      character_id: character_id,
      world_id: world_id,
      reason: name
    })
  end

  defp refusal_name({:cooldown, _ms}), do: :cooldown
  defp refusal_name(reason) when is_atom(reason), do: reason

  # -- /c stuck: ending the wait -----------------------------------------------------------------

  @doc "The player moved to `position`: beyond the tolerance from where it asked, the wait is over."
  @spec moved(map(), non_neg_integer(), {number(), number(), number()}) :: map()
  def moved(state, guid, position) do
    case Map.get(stucks(state), guid) do
      %{from: from} ->
        if Stuck.moved?(from, position), do: cancel(state, guid, :moved), else: state

      nil ->
        state
    end
  end

  @doc "The player took a hit."
  @spec damaged(map(), non_neg_integer()) :: map()
  def damaged(state, guid), do: cancel(state, guid, :damaged)

  @doc "The player left the zone (logout, teleport, instance exit): the wait ends without a word."
  @spec left(map(), non_neg_integer()) :: map()
  def left(state, guid), do: cancel(state, guid, :left)

  @doc """
  End the wait of `guid` for `reason` (`:moved`, `:damaged`, `:combat`, `:died`, `:left`,
  `:cancelled`). The player is told unless it left or died.
  """
  @spec cancel(map(), non_neg_integer(), atom()) :: map()
  def cancel(state, guid, reason) do
    case Map.pop(stucks(state), guid) do
      {nil, _} ->
        state

      {%{timer: timer, character_id: character_id}, rest} ->
        Process.cancel_timer(timer)
        Logger.info("[Stuck] character #{character_id}: wait ended (#{reason})")

        Bezgelor.Events.emit(:stuck_cancelled, %{
          character_id: character_id,
          world_id: state.zone_id,
          reason: reason
        })

        if text = cancel_text(reason), do: say(state, guid, text)
        put_stuck(state, rest)
    end
  end

  defp cancel_text(:moved),
    do:
      "You moved, so /c stuck was cancelled. Stand still and type /c stuck again if you are still stuck."

  defp cancel_text(:damaged), do: "You were hit, so /c stuck was cancelled."
  defp cancel_text(:combat), do: "You are in combat, so /c stuck was cancelled."
  defp cancel_text(:cancelled), do: "/c stuck cancelled."
  defp cancel_text(_), do: nil

  @doc "The wait ran out: move the player if the rules still allow it."
  @spec stuck_fire(map(), non_neg_integer(), reference()) :: map()
  def stuck_fire(state, guid, token) do
    case Map.get(stucks(state), guid) do
      %{token: ^token} = entry ->
        state = put_stuck(state, Map.delete(stucks(state), guid))
        fire(state, guid, entry)

      _ ->
        state
    end
  end

  defp fire(state, guid, entry) do
    info = state.player_info[guid]
    entity = state.entities[guid]

    cond do
      is_nil(info) or is_nil(entity) ->
        state

      info[:ghost] != nil ->
        state

      MapSet.member?(state.players_in_combat, guid) or
          (MapSet.size(state.players_in_combat) > 0 and
             BezgelorWorld.Instances.Rules.instanced?(state.zone_id)) ->
        say(state, guid, cancel_text(:combat))
        emit_cancelled(state, entry, :combat)
        state

      true ->
        case Stuck.destination(%{
               world_id: state.zone_id,
               checkpoint: TeleporterHooks.stuck_checkpoint(state, guid),
               position: entity.position,
               faction_id: Map.get(info.character, :faction_id),
               bind: entry.bind
             }) do
          {:ok, nil, :instance_exit, label} ->
            # Out of the instance: only the connection knows where the player came in.
            Cooldowns.start(entry.character_id)

            send(
              info.connection,
              {:run, self(), make_ref(), &BezgelorWorld.Instances.exit_instance(&1, :stuck)}
            )

            say(state, guid, "You are leaving this place for #{label}.")
            report_exit(state, entry, entity)
            state

          {:ok, location, kind, label} ->
            Cooldowns.start(entry.character_id)
            send(info.connection, {:teleport_to, location})

            say(
              state,
              guid,
              "You are being moved to #{label}." <> leave_hint(state.zone_id, kind)
            )

            report_move(state, entry, entity, location, kind)
            state
        end
    end
  end

  # At an instance's start, say how to leave it (a start that is a trap is no help).
  defp leave_hint(world_id, :instance_start) do
    if BezgelorWorld.Instances.Rules.leavable?(world_id),
      do: " To leave this place, type /c leave.",
      else: ""
  end

  defp leave_hint(_world_id, _kind), do: ""

  defp report_exit(state, entry, entity) do
    {fx, fy, fz} = entity.position

    Logger.info(
      "[Stuck] character #{entry.character_id} leaves world #{state.zone_id} from #{inspect(rounded(entity.position))} " <>
        "(zone #{entity.zone_id}, instance_exit)"
    )

    :telemetry.execute([:bezgelor, :stuck, :moved], %{count: 1}, %{
      kind: :instance_exit,
      world_id: state.zone_id
    })

    Bezgelor.Events.emit(:player_unstuck, %{
      character_id: entry.character_id,
      from_world_id: state.zone_id,
      from_zone_id: entity.zone_id,
      from_x: round1(fx),
      from_y: round1(fy),
      from_z: round1(fz),
      destination: :instance_exit
    })
  end

  defp emit_cancelled(state, entry, reason) do
    Bezgelor.Events.emit(:stuck_cancelled, %{
      character_id: entry.character_id,
      world_id: state.zone_id,
      reason: reason
    })
  end

  # `player.unstuck`: the start and the end, so places where players get stuck show up in the
  # data (docs/design/player-commands.md, "Stuck spots as map bugs").
  defp report_move(state, entry, entity, location, kind) do
    {fx, fy, fz} = entity.position
    {tx, ty, tz} = location.position
    to_world = Map.get(location, :world_id, state.zone_id)

    Logger.info(
      "[Stuck] character #{entry.character_id} moved from #{inspect(rounded(entity.position))} " <>
        "(world #{state.zone_id}, zone #{entity.zone_id}) to #{inspect(rounded(location.position))} (world #{to_world}, #{kind})"
    )

    :telemetry.execute([:bezgelor, :stuck, :moved], %{count: 1}, %{
      kind: kind,
      world_id: state.zone_id
    })

    Bezgelor.Events.emit(:player_unstuck, %{
      character_id: entry.character_id,
      from_world_id: state.zone_id,
      from_zone_id: entity.zone_id,
      from_x: round1(fx),
      from_y: round1(fy),
      from_z: round1(fz),
      to_world_id: to_world,
      to_zone_id: Map.get(location, :zone_id),
      to_x: round1(tx),
      to_y: round1(ty),
      to_z: round1(tz),
      destination: kind,
      distance: round1(Stuck.distance(entity.position, location.position))
    })
  end

  @doc "Is a `/c stuck` wait running for the player? (tests and the snapshot)"
  @spec waiting?(map(), non_neg_integer()) :: boolean()
  def waiting?(state, guid), do: Map.has_key?(stucks(state), guid)

  defp stucks(state), do: Map.get(state, :stuck, %{})
  defp put_stuck(state, stucks), do: Map.put(state, :stuck, stucks)

  @doc false
  def say(state, guid, text) do
    with %{connection: connection} <- state.player_info[guid] do
      {:ok, writer} =
        ServerChat.write(ServerChat.system(text), BezgelorProtocol.PacketWriter.new())

      Connection.send_packet(
        connection,
        ServerChat.opcode(),
        BezgelorProtocol.PacketWriter.to_binary(writer)
      )
    end

    :ok
  end

  defp rounded({x, y, z}), do: {round1(x), round1(y), round1(z)}
  defp round1(v) when is_number(v), do: Float.round(v * 1.0, 1)

  # -- the snapshot --------------------------------------------------------------------------

  @doc """
  What `/c why`, `/c progress` and `/c remember` need about the player `guid`, or `{:error, :not_in_world}`.
  `opts`: `target_guid` (the player's target as the connection knows it) and `quest_ctx` (the
  zone's `quest_ctx/3`: the creatures the player can see and the player as a spell unit).
  Nothing in the state changes.
  """
  @spec snapshot(map(), non_neg_integer(), keyword()) :: {:ok, map()} | {:error, :not_in_world}
  def snapshot(state, guid, opts) do
    with %{character: character} = info <- state.player_info[guid],
         %{position: position} = entity <- state.entities[guid] do
      ctx = Keyword.fetch!(opts, :quest_ctx).(state, entity, info)
      log = Map.get(info, :quests) || QuestLog.new()

      # ctx.unit is a zone player unit with the quest log already; player_facts over the
      # character fills any key that unit lacks or holds as nil (path, achievements). The unit's own
      # values win: the character record's world_zone_id is where the player was at login, while the
      # unit's is the zone the player is in now (an interior such as the Arboretum, 2571, which
      # prerequisite 14313 of quest 6438 asks for); the record's zone put "only in Exo-Lab 71" in
      # `/c why` for a player standing in it.
      unit =
        Unit.player_facts(character, %{quests: log})
        |> Map.merge(ctx.unit, fn _key, fact, live -> if is_nil(live), do: fact, else: live end)
        |> Map.put(:quests, log)

      now = System.monotonic_time(:millisecond)

      {:ok,
       %{
         guid: guid,
         world_id: state.zone_id,
         instance_id: state.instance_id,
         zone_id: entity.zone_id,
         position: position,
         level: entity.level,
         character: character,
         dead?: info[:ghost] != nil,
         in_combat?: MapSet.member?(state.players_in_combat, guid),
         waiting_stuck?: waiting?(state, guid),
         log: log,
         unit: unit,
         cooldowns: BezgelorWorld.Spell.Caster.remaining_cooldowns(info.caster, now),
         visible: ctx.visible_creatures,
         nearby: nearby(state, position, now),
         # The units the player's quest state hides (`Zone.VisibilityGates`).
         hidden: Map.get(info, :gated_units) || MapSet.new(),
         target:
           target_view(
             state,
             Keyword.get(opts, :target_guid) || entity.target_guid,
             guid,
             position,
             now
           ),
         encounter_creature_id: engaged_encounter(state, position),
         counts: counts(state, Keyword.get(opts, :count, []), position, now)
       }}
    else
      _ -> {:error, :not_in_world}
    end
  end

  # For `/c why quest` (`BezgelorWorld.Why.Objective`): the creatures of the given ids in this
  # zone instance, `%{creature_id => %{alive, dead, nearest}}` (`nearest`: the distance to the
  # closest live one, nil with none). Only the ids asked for; `%{}` when none were.
  defp counts(_state, [], _position, _now), do: %{}

  defp counts(state, ids, position, _now) do
    wanted = MapSet.new(ids)

    state.zone_creatures
    |> Creatures.list()
    |> Enum.filter(
      &(MapSet.member?(wanted, &1.entity.creature_id) and not Map.get(&1, :despawned, false))
    )
    |> Enum.reduce(%{}, fn c, acc ->
      entry = Map.get(acc, c.entity.creature_id, %{alive: 0, dead: 0, nearest: nil})

      entry =
        if AI.dead?(c.ai) do
          %{entry | dead: entry.dead + 1}
        else
          # The last stored position: close enough for "how far", without moving anything.
          d = Stuck.distance(position, c.entity.position)

          %{
            entry
            | alive: entry.alive + 1,
              nearest: if(entry.nearest, do: min(entry.nearest, d), else: d)
          }
        end

      Map.put(acc, c.entity.creature_id, entry)
    end)
  end

  # Creatures within the quest view range: `[%{guid, creature_id, name, distance}]`, nearest first.
  defp nearby(state, position, now) do
    state.zone_creatures
    |> Creatures.in_range(position, @quest_view_range, false, now)
    |> Enum.flat_map(fn %{entity: e} ->
      if is_integer(e.creature_id) and e.creature_id > 0,
        do: [
          %{
            guid: e.guid,
            creature_id: e.creature_id,
            name: e.name,
            distance: Stuck.distance(position, e.position)
          }
        ],
        else: []
    end)
    |> Enum.sort_by(& &1.distance)
  end

  # The target as `/c why` explains it: a creature (alive or dead, with who may loot it) or another unit.
  defp target_view(_state, guid, _me, _position, _now) when guid in [nil, 0], do: nil

  defp target_view(state, guid, me, position, now) do
    case Creatures.get(state.zone_creatures, guid, now) do
      %{entity: entity, ai: ai} = creature ->
        dead? = AI.dead?(ai)

        %{
          guid: guid,
          type: :creature,
          creature_id: entity.creature_id,
          name: entity.name,
          level: entity.level,
          faction: entity.faction,
          dead?: dead?,
          ai_state: AI.get_state(ai),
          distance: Stuck.distance(position, entity.position),
          loot: if(dead?, do: loot_view(state, guid, me)),
          tag: Map.get(creature, :tag)
        }

      nil ->
        case Map.get(state.entities, guid) do
          nil ->
            nil

          entity ->
            %{
              guid: guid,
              type: entity.type,
              creature_id: entity.creature_id,
              name: entity.name,
              level: entity.level,
              faction: entity.faction,
              dead?: entity.is_dead,
              distance: Stuck.distance(position, entity.position)
            }
        end
    end
  end

  # What dropped from a corpse: `:mine` (a drop the player may take), `:others` (drops exist, but for
  # another party), `:none`.
  defp loot_view(state, corpse_guid, me) do
    drops =
      case Map.get(state, :loot) do
        %{drops: drops} -> Enum.filter(Map.values(drops), &(&1.owner == corpse_guid))
        _ -> []
      end

    cond do
      drops == [] -> :none
      Enum.any?(drops, &(me in (&1.members || []))) -> :mine
      true -> :others
    end
  end

  # The boss of an encounter that is under way: a creature in combat that the guess index knows as an encounter.
  defp engaged_encounter(state, position) do
    state.zone_creatures
    |> Creatures.list()
    |> Enum.filter(fn %{ai: ai, entity: e} ->
      AI.in_combat?(ai) and is_integer(e.creature_id) and
        match?(%{"encounter" => _}, BezgelorData.Guesses.creature(e.creature_id))
    end)
    |> Enum.min_by(fn c -> Stuck.distance(position, c.entity.position) end, fn -> nil end)
    |> case do
      nil -> nil
      c -> c.entity.creature_id
    end
  end
end
