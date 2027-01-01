defmodule BezgelorWorld.Guild.Core do
  @moduledoc """
  Guilds as pure state transitions: a port of NexusForever's `GuildBase`,
  `Guild`, `GuildManager` and `GlobalGuildManager` (the 19 operations it
  handles) plus what it lacks, designed from the client (bank tab permissions
  and limits, perks, rename, recruitment, make leader, nominate and vote,
  repair limit). `BezgelorWorld.Guild.Manager` owns the state, runs the
  persistence these functions ask for and delivers the packets.

  Every function takes the state and returns `{state, effects}`; a refusal is
  `{state, effects}` with the state unchanged and a result for the requester.
  Effects:

    * `{:send, character_id, struct}` - a packet for one player (if online)
    * `{:guild, guild_id, struct}` - a packet for every online member
    * `{:persist, op}` - a `BezgelorDb.Guilds.apply_ops/1` operation; the
      manager applies all of one call's operations in one transaction before
      adopting the new state (a failure keeps the old state)
    * `{:event, guild_id, attrs}` - a log line: persisted, then broadcast to the
      guild as `ServerGuildEventLogChange`
    * `{:nameplate, character_id}` - the character's nameplate guild changed
    * `{:progress, character_id, event}` - an achievement trigger
    * `{:telemetry, name, measurements, metadata}`, `{:log, level, text}`
    * `{:reply, character_id, kind, data}` - answers the manager fulfils (the
      roster, logs) when they need data it has

  ## State

      %{guilds: %{id => guild}, chars: %{character_id => facts}, online: MapSet,
        by_char: %{character_id => [guild_id]}, affiliation: %{character_id => guild_id},
        names: %{{type, lowercase name} => guild_id}, invites: %{character_id => invite}}

  A guild: `%{id, type, name, flags, leader_id, created_at, ranks: %{index =>
  rank}, members: %{character_id => member}, motd, info, standard: %{background,
  foreground, scan_lines}, influence, bonus_influence, money, war_coins,
  bank_tab_names, perks: %{perk_id => active_until | nil}, classification,
  recruit_description, recruit_min_level, recruit_demands, pvp, election}`.

  ## Differences from NexusForever

  Listed in docs/research/2026-10-11-guilds.md; the main ones: a promotion can
  never make a second leader (`MakeLeader` does that, atomically); a kicked or
  departed member's nameplate falls back to another guild; an invite expires;
  an ignored inviter's invite is dropped silently; circles and guilds may cross
  factions;
  the permission mask is clamped to the permissions the guild type has; nothing
  crashes on a bad request (NexusForever throws).
  """

  import Bitwise

  alias BezgelorProtocol.Packets.World.Guild.Messages, as: P
  alias BezgelorProtocol.Packets.World.{ServerAchievementList, ServerAchievementUpdate}
  alias BezgelorWorld.Guild.{Permissions, Result, Rules, Types, View}
  alias BezgelorWorld.Progress.Achievements
  alias BezgelorWorld.Spell.{Prerequisite, Unit}

  @invite_seconds 120
  @vote_seconds 86_400
  @vote_cooldown_seconds 7 * 86_400
  @perk_days 1.0
  @lowest_rank 9

  @type state :: map()
  @type effects :: [tuple()]

  @doc "Empty state."
  def new do
    %{
      guilds: %{},
      chars: %{},
      online: MapSet.new(),
      by_char: %{},
      affiliation: %{},
      names: %{},
      invites: %{}
    }
  end

  @doc "How long an invitation stays open, in seconds."
  def invite_seconds, do: @invite_seconds

  ## Reading

  @doc "A guild by id."
  def guild(state, id), do: Map.get(state.guilds, id)

  @doc "The guild ids a character belongs to."
  def guild_ids(state, cid), do: Map.get(state.by_char, cid, [])

  @doc "The guilds a character belongs to."
  def guilds_of(state, cid), do: for(id <- guild_ids(state, cid), do: state.guilds[id])

  @doc "The guild of a type a character belongs to, or nil (the first for circles)."
  def guild_of_type(state, cid, type),
    do: Enum.find(guilds_of(state, cid), &(&1.type == type))

  @doc "The member's rank record, or nil."
  def rank_of(guild, cid) do
    case guild.members[cid] do
      %{rank: index} -> Map.get(guild.ranks, index)
      nil -> nil
    end
  end

  @doc "Does the member's rank have the permission?"
  def can?(guild, cid, permission) do
    case rank_of(guild, cid) do
      %{permissions: mask} -> Permissions.has?(mask, permission)
      nil -> false
    end
  end

  @doc "The member of a guild with this name (case-insensitive), `{character_id, member}` or nil."
  def find_member(state, guild, name) do
    lower = name |> to_string() |> String.trim() |> BezgelorDb.BotNames.bare() |> String.downcase()

    Enum.find(guild.members, fn {cid, _} ->
      String.downcase(get_in(state.chars, [cid, :name]) || "") == lower
    end)
  end

  @doc "The name of a character, or a placeholder."
  def name_of(state, cid), do: get_in(state.chars, [cid, :name]) || "Unknown"

  ## Loading

  @doc "Add a guild (from the database or just created) to the state."
  @spec add_guild(state(), map()) :: state()
  def add_guild(state, guild) do
    by_char =
      Enum.reduce(Map.keys(guild.members), state.by_char, fn cid, acc ->
        Map.update(acc, cid, [guild.id], &Enum.uniq(&1 ++ [guild.id]))
      end)

    %{
      state
      | guilds: Map.put(state.guilds, guild.id, guild),
        by_char: by_char,
        names: Map.put(state.names, {guild.type, String.downcase(guild.name)}, guild.id)
    }
  end

  @doc "Remember what we know about characters (name, class, level, last online)."
  @spec put_chars(state(), %{integer() => map()}) :: state()
  def put_chars(state, chars), do: %{state | chars: Map.merge(state.chars, chars)}

  @doc "Set the nameplate guild of a character (loaded from the database)."
  def put_affiliation(state, cid, nil), do: %{state | affiliation: Map.delete(state.affiliation, cid)}
  def put_affiliation(state, cid, gid), do: %{state | affiliation: Map.put(state.affiliation, cid, gid)}

  ## Registering

  @doc """
  The checks NexusForever's `CanRegisterGuild` makes, in its order, for a new
  guild of `req.type`: the founder's count of that type, the name, its
  uniqueness, the rank titles and (for guilds) the holomark. Returns `:ok` or
  `{:error, result_atom, name}`. Funds, level and the registrar are the
  caller's (they need the account and the zone).
  """
  @spec check_register(state(), integer(), map()) :: :ok | {:error, atom(), String.t()}
  def check_register(state, cid, req) do
    count = Enum.count(guilds_of(state, cid), &(&1.type == req.type))

    cond do
      not Types.valid?(req.type) -> {:error, :unable_to_process, req.name}
      count >= Types.max_per_character(req.type) -> {:error, Types.at_max_result(req.type), req.name}
      not Rules.valid_name?(req.name) -> {:error, :invalid_guild_name, req.name}
      Map.has_key?(state.names, {req.type, String.downcase(req.name)}) -> {:error, :guild_name_unavailable, req.name}
      not Enum.all?([req.master_title, req.council_title, req.member_title], &Rules.valid_rank_name?/1) ->
        {:error, :invalid_rank_name, req.master_title}
      req.type == 1 and not Rules.valid_standard?(req.standard) -> {:error, :invalid_standard, ""}
      true -> :ok
    end
  end

  @doc """
  A new guild exists (the database created it with its founder as leader): add
  it and tell the founder (`YouCreated`, the guild, the roster).
  """
  @spec created(state(), map(), map(), DateTime.t()) :: {state(), effects()}
  def created(state, guild, chars, now) do
    cid = guild.leader_id
    state = state |> put_chars(chars) |> add_guild(guild)
    {state, effects} = joined(state, guild.id, cid, :you_created, now)

    {state,
     effects ++
       [
         {:log, :info, "[Guild] #{name_of(state, cid)} (#{cid}) registered #{Types.name(guild.type)} #{inspect(guild.name)} (#{guild.id})"},
         {:telemetry, [:bezgelor, :guild, :created], %{count: 1}, %{type: guild.type, character_id: cid, guild_id: guild.id}},
         {:progress, cid, {:guild_joined, guild.type}}
       ]}
  end

  # A character joined `gid` (created it, or accepted an invite): its packets,
  # the news and the others' member change.
  defp joined(state, gid, cid, reason, now) do
    guild = state.guilds[gid]
    first? = Map.get(state.affiliation, cid) == nil
    state = if first?, do: put_affiliation(state, cid, gid), else: state

    nameplate? = Map.get(state.affiliation, cid) == gid

    effects =
      [
        {:send, cid, %P.Result{id: gid, target_name: guild.name, result: Result.code(reason)}},
        {:send, cid,
         %P.Join{
           guild: View.guild_data(guild, state.chars, state.online, now),
           self: View.member(guild, state.chars, state.online, cid, now),
           withdraw: View.withdraw_info(guild, cid, now),
           nameplate: nameplate?
         }},
        {:send, cid, roster(state, guild, now)},
        {:guild, gid, member_change(state, guild, cid, now)}
      ] ++
        if(first?,
          do: [
            {:persist, {:affiliation, cid, gid}},
            {:nameplate, cid},
            {:send, cid, %P.NameplateChange{id: gid}}
          ],
          else: []
        )

    {state, effects}
  end

  ## Presence

  @doc "A character logged in: its guild init (empty without a guild), then each guild is told."
  @spec login(state(), integer(), DateTime.t()) :: {state(), effects()}
  def login(state, cid, now) do
    state = %{state | online: MapSet.put(state.online, cid)}
    guilds = guilds_of(state, cid)

    init = [{:send, cid, init(state, cid, now)}]

    tell =
      Enum.flat_map(guilds, fn g ->
        [
          {:guild, g.id, member_change(state, g, cid, now)},
          {:guild, g.id, result(g.id, :member_online, name_of(state, cid))}
        ]
      end)

    # The guild's own achievements (their progress is the guild's, not the player's), as the list
    # (ServerAchievementInit), like NexusForever. Never as an update: the client announces every
    # completed row of one as just earned (0x140643f00 fires AchievementGranted unless its sixth
    # argument is set, which only the init's handler 0x1403ecc20 does; GitHub #2724).
    achievements =
      for g <- guilds, g.achievements != %{} do
        entries = Achievements.client_entries(%{rows: g.achievements})
        {:send, cid, %ServerAchievementList{achievements: entries}}
      end

    {state, init ++ tell ++ achievements}
  end

  # ServerGuildInit at login: the character's guilds, sent even with none (an empty list). The
  # client's session starts with its guild list "loading" (GuildLib.IsLoading, set when the session
  # is built at an entry from character select, 0x1405814b0) and only ServerGuildInit clears it
  # (0x140583ca0); ServerGuildJoin does not. While it loads, the Guild tab shows the join / register
  # screen (GuildMain.lua OnGuildOn), so a guild registered without an init never showed until the
  # next login. A teleport keeps the session and its list, so a re-entry on the same connection
  # needs no init (Manager.handle_cast/2 :login).
  defp init(state, cid, now) do
    guilds = guilds_of(state, cid)
    affiliated = Map.get(state.affiliation, cid)
    index = Enum.find_index(guilds, &(&1.id == affiliated)) || 0

    %P.Init{
      nameplate_index: index,
      guilds: Enum.map(guilds, &View.guild_data(&1, state.chars, state.online, now)),
      selves: Enum.map(guilds, &View.member(&1, state.chars, state.online, cid, now)),
      withdraw: Enum.map(guilds, &View.withdraw_info(&1, cid, now))
    }
  end

  @doc "A member left the world: the others are told (and see the logout time)."
  @spec logout(state(), integer(), DateTime.t()) :: {state(), effects()}
  def logout(state, cid, now) do
    state =
      if cid in MapSet.to_list(state.online) do
        chars = Map.update(state.chars, cid, %{last_online: now}, &Map.put(&1, :last_online, now))
        %{state | online: MapSet.delete(state.online, cid), chars: chars}
      else
        state
      end

    tell =
      Enum.flat_map(guilds_of(state, cid), fn g ->
        [
          {:guild, g.id, member_change(state, g, cid, now)},
          {:guild, g.id, result(g.id, :member_offline, name_of(state, cid))}
        ]
      end)

    {state, tell}
  end

  @doc "A character's facts changed (level, class, name): tell their guilds."
  @spec char_updated(state(), integer(), map(), DateTime.t()) :: {state(), effects()}
  def char_updated(state, cid, facts, now) do
    state = %{state | chars: Map.update(state.chars, cid, facts, &Map.merge(&1, facts))}

    {state, for(g <- guilds_of(state, cid), do: {:guild, g.id, member_change(state, g, cid, now)})}
  end

  ## Invites

  @doc """
  `MemberInvite`: `actor` invites `target` (`%{character_id, name, faction}`
  of an online player, or nil when there is none by that name).
  `ignored?` is whether the target ignores the inviter.
  """
  @spec invite(state(), integer(), integer(), map() | nil, boolean(), DateTime.t()) :: {state(), effects()}
  def invite(state, actor, gid, target, ignored?, now) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- need(guild, actor, :invite),
         {:ok, target} <- online_target(target),
         :ok <- same_faction(state, guild, actor, target),
         :ok <- not_member(guild, target),
         :ok <- guild_has_room(guild, target.name),
         :ok <- target_can_join(state, guild, target),
         :ok <- no_invite_pending(state, target) do
      if ignored? do
        # Dropped silently: the inviter is told as if it were sent.
        {state, [{:send, actor, result(gid, :invite_sent, target.name)}]}
      else
        invite = %{
          guild_id: gid,
          inviter: actor,
          inviter_name: name_of(state, actor),
          expires_at: DateTime.add(now, @invite_seconds, :second)
        }

        {%{state | invites: Map.put(state.invites, target.character_id, invite)},
         [
           {:send, target.character_id,
            %P.Invite{
              inviter: invite.inviter_name,
              guild_name: guild.name,
              flags: guild.flags,
              type: guild.type
            }},
           {:send, actor, result(gid, :invite_sent, target.name)},
           {:log, :info, "[Guild] #{invite.inviter_name} invited #{target.name} to #{guild.name} (#{gid})"},
           {:telemetry, [:bezgelor, :guild, :invite], %{count: 1}, %{type: guild.type}}
         ]}
      end
    else
      {:error, reason, name} -> refuse(state, actor, gid, :invite, reason, name)
    end
  end

  @doc "`ClientGuildInviteResponse`."
  @spec respond_invite(state(), integer(), boolean(), DateTime.t()) :: {state(), effects()}
  def respond_invite(state, cid, accepted?, now) do
    case Map.pop(state.invites, cid) do
      {nil, _} ->
        {state, [{:send, cid, %P.Result{id: 0, result: Result.code(:no_pending_invites)}}]}

      {invite, invites} ->
        state = %{state | invites: invites}

        cond do
          DateTime.compare(now, invite.expires_at) != :lt ->
            {state, [{:send, cid, result(invite.guild_id, :pending_invite_expired, "")}]}

          not accepted? ->
            {state,
             [
               {:send, invite.inviter, result(invite.guild_id, :invite_declined, name_of(state, cid))},
               {:log, :info, "[Guild] #{name_of(state, cid)} declined the invite to #{invite.guild_id}"}
             ]}

          true ->
            accept_invite(state, cid, invite, now)
        end
    end
  end

  defp accept_invite(state, cid, invite, now) do
    gid = invite.guild_id

    with %{} = guild <- state.guilds[gid],
         :ok <- not_member(guild, %{character_id: cid}),
         :ok <- guild_has_room(guild, name_of(state, cid)),
         :ok <- target_can_join(state, guild, %{character_id: cid}) do
      {state, effects} = add_member(state, guild, cid, @lowest_rank, now)

      {state,
       [{:send, invite.inviter, result(gid, :invite_accepted, name_of(state, cid))} | effects] ++
         [
           {:log, :info, "[Guild] #{name_of(state, cid)} (#{cid}) joined #{guild.name} (#{gid})"},
           {:telemetry, [:bezgelor, :guild, :joined], %{count: 1}, %{type: guild.type}},
           {:progress, cid, {:guild_joined, guild.type}}
         ]}
    else
      nil -> {state, [{:send, cid, result(gid, :not_a_guild, "")}]}
      {:error, reason, name} -> refuse(state, cid, gid, :accept_invite, reason, name)
    end
  end

  # Add `cid` to `guild` at `rank` and tell everyone.
  defp add_member(state, guild, cid, rank, now) do
    member = %{rank: rank, note: "", plot: -1, recruitment: 0, joined_at: now, withdraw: nil}
    guild = %{guild | members: Map.put(guild.members, cid, member)}

    state = %{
      state
      | guilds: Map.put(state.guilds, guild.id, guild),
        by_char: Map.update(state.by_char, cid, [guild.id], &Enum.uniq(&1 ++ [guild.id]))
    }

    {state, effects} = joined(state, guild.id, cid, :you_joined, now)

    {state,
     [{:persist, {:member, guild.id, cid, %{rank: rank, note: "", joined_at: now}}} | effects] ++
       [{:event, guild.id, %{type: 3, character_id: cid, at: now}}]}
  end

  @doc "Drop invitations that ran out; the invitee is told."
  @spec expire_invites(state(), DateTime.t()) :: {state(), effects()}
  def expire_invites(state, now) do
    {expired, kept} =
      Enum.split_with(state.invites, fn {_, i} -> DateTime.compare(now, i.expires_at) != :lt end)

    effects =
      for {cid, i} <- expired do
        {:send, cid, result(i.guild_id, :pending_invite_expired, "")}
      end

    {%{state | invites: Map.new(kept)}, effects}
  end

  ## Leaving, kicking, disbanding

  @doc "`MemberQuit`."
  @spec quit(state(), integer(), integer(), DateTime.t()) :: {state(), effects()}
  def quit(state, cid, gid, now) do
    with {:ok, guild} <- member_guild(state, cid, gid),
         :ok <- leader_cannot_leave(guild, cid) do
      name = name_of(state, cid)
      {state, effects} = remove_member(state, guild, cid, :you_quit, now)

      {state,
       effects ++
         [
           {:guild, gid, result(gid, :member_quit, name)},
           {:log, :info, "[Guild] #{name} (#{cid}) left #{guild.name} (#{gid})"},
           {:telemetry, [:bezgelor, :guild, :left], %{count: 1}, %{reason: :quit, type: guild.type, character_id: cid, guild_id: gid}}
         ]}
    else
      {:error, reason, name} -> refuse(state, cid, gid, :quit, reason, name)
    end
  end

  @doc "`MemberRemove` (kick)."
  @spec kick(state(), integer(), integer(), String.t(), DateTime.t()) :: {state(), effects()}
  def kick(state, actor, gid, name, now) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- need(guild, actor, :kick),
         {:ok, {target, tm}} <- target_member(state, guild, name),
         :ok <- outranks(guild, actor, tm.rank, :cannot_kick_higher_or_equal_ranked_member),
         :ok <- leader_cannot_leave(guild, target) do
      {state, effects} = remove_member(state, guild, target, :kicked_you, now)

      {state,
       effects ++
         [
           {:guild, gid, result(gid, :kicked_member, name_of(state, target))},
           {:log, :info, "[Guild] #{name_of(state, actor)} kicked #{name_of(state, target)} from #{guild.name} (#{gid})"},
           {:telemetry, [:bezgelor, :guild, :left], %{count: 1}, %{reason: :kicked, type: guild.type, character_id: target, guild_id: gid}}
         ]}
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :kick, reason, ref)
    end
  end

  # `reason` is the result the leaver gets (YouQuit, KickedYou, GuildDisbanded).
  defp remove_member(state, guild, cid, reason, now) do
    gid = guild.id
    guild = %{guild | members: Map.delete(guild.members, cid)}
    by_char = Map.update(state.by_char, cid, [], &List.delete(&1, gid))

    state = %{state | guilds: Map.put(state.guilds, gid, guild), by_char: by_char}

    # The nameplate falls back to another guild, or goes.
    {state, plate_effects} =
      if Map.get(state.affiliation, cid) == gid do
        case Map.get(by_char, cid, []) do
          [next | _] ->
            {put_affiliation(state, cid, next),
             [{:persist, {:affiliation, cid, next}}, {:nameplate, cid}, {:send, cid, %P.NameplateChange{id: next}}]}

          [] ->
            {put_affiliation(state, cid, nil), [{:persist, {:affiliation, cid, nil}}, {:nameplate, cid}]}
        end
      else
        {state, []}
      end

    effects =
      [
        {:persist, {:delete_member, gid, cid}},
        {:send, cid, result(gid, reason, guild.name)},
        {:send, cid, %P.Remove{id: gid}},
        {:guild, gid,
         %P.MemberRemove{
           id: gid,
           member: {BezgelorWorld.Social.realm_id(), cid},
           member_count: map_size(guild.members),
           online_count: View.online_count(guild, state.online)
         }},
        {:event, gid, %{type: 4, character_id: cid, at: now}}
      ] ++ plate_effects

    {state, effects}
  end

  @doc "Remove a member as a game master (they get the kicked message)."
  @spec remove_by_admin(state(), map(), integer(), String.t(), DateTime.t()) :: {state(), effects()}
  def remove_by_admin(state, guild, cid, by, now) do
    {state, effects} = remove_member(state, guild, cid, :kicked_you, now)

    {state,
     effects ++
       [
         {:guild, guild.id, result(guild.id, :kicked_member, name_of(state, cid))},
         {:log, :info, "[Guild] #{by} removed #{name_of(state, cid)} (#{cid}) from #{guild.name} (#{guild.id})"},
         {:telemetry, [:bezgelor, :guild, :left], %{count: 1}, %{reason: :admin, type: guild.type, character_id: cid, guild_id: guild.id}}
       ]}
  end

  @doc "Flag a guild for a forced rename: its leader is asked for a new name."
  @spec force_rename(state(), map(), String.t()) :: {state(), effects()}
  def force_rename(state, guild, by) do
    flags = guild.flags ||| Types.flag(:rename)
    guild = %{guild | flags: flags}

    {%{state | guilds: Map.put(state.guilds, guild.id, guild)},
     [
       {:persist, {:guild, guild.id, %{flags: flags}}},
       {:guild, guild.id, %P.Flags{id: guild.id, flags: flags}},
       {:log, :info, "[Guild] #{by} flagged #{guild.name} (#{guild.id}) for a rename"}
     ]}
  end

  @doc "Give or take influence as a game master (it stays between 0 and the cap)."
  @spec admin_influence(state(), map(), integer(), String.t(), DateTime.t()) :: {state(), effects()}
  def admin_influence(state, guild, amount, by, now) do
    value = (guild.influence + amount) |> max(0) |> min(Types.influence_cap())
    guild = %{guild | influence: value}

    {%{state | guilds: Map.put(state.guilds, guild.id, guild)},
     [
       {:persist, {:data, guild.id, %{influence: value}}},
       {:guild, guild.id, influence_packet(guild, now)},
       {:log, :info, "[Guild] #{by} changed the influence of #{guild.name} (#{guild.id}) by #{amount} to #{value}"}
     ]}
  end

  @doc "`Disband`: the leader dissolves the guild."
  @spec disband(state(), integer(), integer(), DateTime.t()) :: {state(), effects()}
  def disband(state, actor, gid, now) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- need_leader(guild, actor) do
      disband_guild(state, guild, name_of(state, actor), now)
    else
      {:error, reason, name} -> refuse(state, actor, gid, :disband, reason, name)
    end
  end

  @doc "Dissolve a guild (the leader's `Disband`, or a game master); every member is told."
  @spec disband_guild(state(), map(), String.t(), DateTime.t()) :: {state(), effects()}
  def disband_guild(state, guild, by, _now) do
    gid = guild.id
    members = Map.keys(guild.members)

    {state, plate_effects} =
      Enum.reduce(members, {state, []}, fn cid, {st, acc} ->
        by_char = Map.update(st.by_char, cid, [], &List.delete(&1, gid))
        st = %{st | by_char: by_char}

        if Map.get(st.affiliation, cid) == gid do
          case Map.get(by_char, cid, []) do
            [next | _] ->
              {put_affiliation(st, cid, next),
               acc ++ [{:persist, {:affiliation, cid, next}}, {:nameplate, cid}, {:send, cid, %P.NameplateChange{id: next}}]}

            [] ->
              {put_affiliation(st, cid, nil), acc ++ [{:persist, {:affiliation, cid, nil}}, {:nameplate, cid}]}
          end
        else
          {st, acc}
        end
      end)

    state = %{
      state
      | guilds: Map.delete(state.guilds, gid),
        names: Map.delete(state.names, {guild.type, String.downcase(guild.name)}),
        invites: state.invites |> Enum.reject(fn {_, i} -> i.guild_id == gid end) |> Map.new()
    }

    tell =
      Enum.flat_map(members, fn cid ->
        [{:send, cid, result(gid, :guild_disbanded, guild.name)}, {:send, cid, %P.Remove{id: gid}}]
      end)

    {state,
     [{:persist, {:disband, gid}}] ++ tell ++ plate_effects ++
       [
         {:disbanded, guild},
         {:log, :info, "[Guild] #{Types.name(guild.type)} #{inspect(guild.name)} (#{gid}) disbanded by #{by}"},
         {:telemetry, [:bezgelor, :guild, :disbanded], %{count: 1}, %{type: guild.type, guild_id: gid, participant_character_ids: members}}
       ]}
  end

  ## Members: promote, demote, notes, leader

  @doc "`MemberPromote`."
  @spec promote(state(), integer(), integer(), String.t(), DateTime.t()) :: {state(), effects()}
  def promote(state, actor, gid, name, now) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- need(guild, actor, :change_member_rank),
         {:ok, {target, tm}} <- target_member(state, guild, name),
         :ok <- outranks(guild, actor, tm.rank, :cannot_promote),
         {:ok, new_rank} <- rank_above(guild, tm.rank) do
      change_rank(state, guild, actor, target, new_rank, :promoted_member, now)
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :promote, reason, ref)
    end
  end

  @doc "`MemberDemote`."
  @spec demote(state(), integer(), integer(), String.t(), DateTime.t()) :: {state(), effects()}
  def demote(state, actor, gid, name, now) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- need(guild, actor, :change_member_rank),
         {:ok, {target, tm}} <- target_member(state, guild, name),
         :ok <- outranks(guild, actor, tm.rank, :cannot_demote),
         {:ok, new_rank} <- rank_below(guild, tm.rank) do
      change_rank(state, guild, actor, target, new_rank, :demoted_member, now)
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :demote, reason, ref)
    end
  end

  # The next rank up that exists. Rank 0 is only reached with MakeLeader.
  defp rank_above(guild, rank) do
    candidate = rank - 1

    cond do
      rank <= 1 -> {:error, :cannot_promote, ""}
      true ->
        found = candidate..1//-1 |> Enum.find(&Map.has_key?(guild.ranks, &1))
        if found, do: {:ok, found}, else: {:error, :cannot_promote, ""}
    end
  end

  defp rank_below(guild, rank) do
    cond do
      rank >= @lowest_rank -> {:error, :cannot_demote_lowest_rank, ""}
      true ->
        found = (rank + 1)..@lowest_rank |> Enum.find(&Map.has_key?(guild.ranks, &1))
        if found, do: {:ok, found}, else: {:error, :cannot_demote_lowest_rank, ""}
    end
  end

  # Move a member to `new_rank`: persisted, announced, logged.
  defp change_rank(state, guild, actor, target, new_rank, result_atom, now) do
    gid = guild.id
    old_rank = guild.members[target].rank
    guild = put_in(guild.members[target].rank, new_rank)
    state = %{state | guilds: Map.put(state.guilds, gid, guild)}
    name = name_of(state, target)

    {state,
     [
       {:persist, {:member, gid, target, %{rank: new_rank}}},
       {:guild, gid, member_change(state, guild, target, now)},
       {:guild, gid, result(gid, result_atom, name)},
       {:event, gid, %{type: 5, character_id: target, item_id: old_rank, amount: new_rank, at: now}},
       {:log, :info,
        "[Guild] #{name_of(state, actor)} changed #{name} from rank #{old_rank} to #{new_rank} in #{guild.name} (#{gid})"},
       {:telemetry, [:bezgelor, :guild, :rank_changed], %{count: 1}, %{from: old_rank, to: new_rank}}
     ] ++ chat_changed(guild, target)}
  end

  # Chat membership follows the rank's permissions; the manager refreshes its mirror after each call.
  defp chat_changed(_guild, _cid), do: []

  @doc "`MakeLeader`: the leader hands the guild to another member (who becomes rank 0, the old leader rank 1)."
  @spec make_leader(state(), integer(), integer(), String.t(), DateTime.t()) :: {state(), effects()}
  def make_leader(state, actor, gid, name, now) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- need_leader(guild, actor),
         {:ok, {target, _tm}} <- target_member(state, guild, name),
         :ok <- not_the_leader(guild, target, state) do
      transfer_leadership(state, guild, target, name_of(state, actor), now)
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :make_leader, reason, ref)
    end
  end

  @doc "Make `target` the leader (a vote, `MakeLeader` or a game master); the old leader becomes rank 1."
  @spec transfer_leadership(state(), map(), integer(), String.t(), DateTime.t()) :: {state(), effects()}
  def transfer_leadership(state, guild, target, by, now) do
    gid = guild.id
    old = guild.leader_id
    old_rank = guild.members[target].rank
    second = if Map.has_key?(guild.ranks, 1), do: 1, else: @lowest_rank

    members = guild.members |> put_in([target, :rank], 0)
    members = if old && Map.has_key?(members, old), do: put_in(members[old][:rank], second), else: members
    guild = %{guild | members: members, leader_id: target}
    state = %{state | guilds: Map.put(state.guilds, gid, guild)}
    name = name_of(state, target)

    {state,
     [
       {:persist, {:member, gid, target, %{rank: 0}}},
       {:persist, {:guild, gid, %{leader_id: target}}}
     ] ++
       if(old && old != target, do: [{:persist, {:member, gid, old, %{rank: second}}}], else: []) ++
       [
         {:guild, gid, member_change(state, guild, target, now)},
         {:guild, gid, result(gid, :promoted_to_guild_master, name)},
         {:event, gid, %{type: 5, character_id: target, item_id: old_rank, amount: 0, at: now}},
         {:log, :info, "[Guild] #{name} became leader of #{guild.name} (#{gid}) by #{by}"},
         {:telemetry, [:bezgelor, :guild, :leader_changed], %{count: 1}, %{type: guild.type}}
       ] ++
       if(old && old != target,
         do: [
           {:guild, gid, member_change(state, guild, old, now)},
           {:event, gid, %{type: 5, character_id: old, item_id: 0, amount: second, at: now}}
         ],
         else: []
       )}
  end

  @doc "`EditPlayerNote`: a member's own note."
  @spec edit_note(state(), integer(), integer(), String.t(), DateTime.t()) :: {state(), effects()}
  def edit_note(state, cid, gid, text, now) do
    with {:ok, guild} <- member_guild(state, cid, gid),
         true <- Rules.valid_note?(text) || {:error, :invalid_member_note, ""} do
      guild = put_in(guild.members[cid].note, text)
      state = %{state | guilds: Map.put(state.guilds, gid, guild)}

      {state,
       [
         {:persist, {:member, gid, cid, %{note: text}}},
         {:guild, gid, member_change(state, guild, cid, now)}
       ]}
    else
      {:error, reason, ref} -> refuse(state, cid, gid, :edit_note, reason, ref)
    end
  end

  ## Ranks

  @doc "`RankAdd`."
  @spec rank_add(state(), integer(), integer(), integer(), String.t(), integer()) :: {state(), effects()}
  def rank_add(state, actor, gid, index, name, mask) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- need(guild, actor, :create_and_remove_rank),
         :ok <- valid_new_rank_index(guild, index, name),
         :ok <- unique_rank_name(guild, name),
         :ok <- valid_rank_name(name) do
      rank = %{
        name: name,
        permissions: Permissions.clamp(mask, guild.type),
        bank_permissions: 0,
        money_limit: 0,
        repair_limit: 0
      }

      guild = put_in(guild.ranks[index], rank)

      commit_ranks(state, guild, [
        {:persist, {:rank, gid, index, rank_attrs(rank)}},
        {:guild, gid, result(gid, :rank_created, name, index)}
      ])
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :rank_add, reason, ref)
    end
  end

  @doc "`RankDelete`."
  @spec rank_delete(state(), integer(), integer(), integer()) :: {state(), effects()}
  def rank_delete(state, actor, gid, index) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- need(guild, actor, :create_and_remove_rank),
         {:ok, rank} <- existing_rank(guild, index),
         :ok <- outranks(guild, actor, index, :can_only_modify_lower_ranks),
         :ok <- deletable_rank(guild, index) do
      guild = %{guild | ranks: Map.delete(guild.ranks, index)}

      commit_ranks(state, guild, [
        {:persist, {:delete_rank, gid, index}},
        {:guild, gid, result(gid, :rank_deleted, rank.name, index)}
      ])
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :rank_delete, reason, ref)
    end
  end

  @doc """
  `RankRename`: a lower rank, or the leader's own rank by the leader. The
  client's rank editor offers the leader rank's name and locks only its
  permissions (GuildRoster.lua `OnRemoveRankBtnSignal`).
  """
  @spec rank_rename(state(), integer(), integer(), integer(), String.t()) :: {state(), effects()}
  def rank_rename(state, actor, gid, index, name) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- need(guild, actor, :rename_rank, :rank_lacks_rank_rename_permission),
         {:ok, _rank} <- existing_rank(guild, index),
         :ok <- rank_renamable(guild, actor, index),
         :ok <- unique_rank_name(guild, name),
         :ok <- valid_rank_name(name) do
      guild = put_in(guild.ranks[index].name, name)

      commit_ranks(state, guild, [
        {:persist, {:rank, gid, index, %{name: name}}},
        {:guild, gid, result(gid, :rank_renamed, name, index)}
      ])
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :rank_rename, reason, ref)
    end
  end

  @doc "`RankPermissions`: set a lower rank's permission mask."
  @spec rank_permissions(state(), integer(), integer(), integer(), integer()) :: {state(), effects()}
  def rank_permissions(state, actor, gid, index, mask) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- need(guild, actor, :edit_lower_rank_permissions),
         {:ok, rank} <- existing_rank(guild, index),
         :ok <- outranks(guild, actor, index, :can_only_modify_lower_ranks) do
      mask = Permissions.clamp(mask, guild.type)
      guild = put_in(guild.ranks[index].permissions, mask)

      commit_ranks(state, guild, [
        {:persist, {:rank, gid, index, %{permissions: mask}}},
        {:guild, gid, result(gid, :rank_modified, rank.name, index)}
      ])
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :rank_permissions, reason, ref)
    end
  end

  @doc "`BankTabPermissions`: the six bits per tab of a lower rank."
  @spec rank_bank_permissions(state(), integer(), integer(), integer(), integer()) :: {state(), effects()}
  def rank_bank_permissions(state, actor, gid, index, bits) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- need(guild, actor, :edit_lower_rank_permissions),
         :ok <- bank_guild(guild),
         {:ok, rank} <- existing_rank(guild, index),
         :ok <- outranks(guild, actor, index, :can_only_modify_lower_ranks) do
      bits = Permissions.clean_bank(bits)
      guild = put_in(guild.ranks[index].bank_permissions, bits)

      commit_ranks(state, guild, [
        {:persist, {:rank, gid, index, %{bank_permissions: bits}}},
        {:guild, gid, result(gid, :rank_modified, rank.name, index)}
      ])
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :bank_tab_permissions, reason, ref)
    end
  end

  @doc "`WithdrawalLimitChange` (`field: :money_limit`) and `RepairLimitChange` (`field: :repair_limit`): a lower rank's daily limit in copper (`-1` unlimited)."
  @spec rank_limit(state(), integer(), integer(), integer(), :money_limit | :repair_limit, integer()) ::
          {state(), effects()}
  def rank_limit(state, actor, gid, index, field, limit) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- need(guild, actor, :edit_lower_rank_permissions),
         :ok <- bank_guild(guild),
         {:ok, rank} <- existing_rank(guild, index),
         :ok <- outranks(guild, actor, index, :can_only_modify_lower_ranks) do
      guild = put_in(guild.ranks[index][field], limit)
      column = if field == :money_limit, do: :money_withdrawal_limit, else: :repair_limit

      commit_ranks(state, guild, [
        {:persist, {:rank, gid, index, %{column => limit}}},
        {:guild, gid, result(gid, :rank_modified, rank.name, index)}
      ])
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :rank_limit, reason, ref)
    end
  end

  defp commit_ranks(state, guild, effects) do
    state = %{state | guilds: Map.put(state.guilds, guild.id, guild)}
    {state, [{:guild, guild.id, %P.RankChange{id: guild.id, ranks: View.ranks(guild)}} | effects]}
  end

  defp rank_attrs(rank) do
    %{
      name: rank.name,
      permissions: rank.permissions,
      bank_permissions: rank.bank_permissions,
      money_withdrawal_limit: rank.money_limit,
      repair_limit: rank.repair_limit
    }
  end

  # A lower rank, or the leader's own (index 0) by the leader.
  defp rank_renamable(guild, actor, index),
    do: if(index == 0 and guild.members[actor].rank == 0, do: :ok, else: outranks(guild, actor, index, :can_only_modify_lower_ranks))

  defp valid_new_rank_index(guild, index, name) do
    cond do
      index not in 1..9 -> {:error, :invalid_rank, name}
      Map.has_key?(guild.ranks, index) -> {:error, :invalid_rank, name}
      true -> :ok
    end
  end

  defp existing_rank(guild, index) do
    case Map.fetch(guild.ranks, index) do
      {:ok, rank} -> {:ok, rank}
      :error -> {:error, :invalid_rank, ""}
    end
  end

  defp deletable_rank(guild, index) do
    cond do
      index < 2 or index > 8 -> {:error, :cannot_delete_default_ranks, ""}
      Enum.any?(guild.members, fn {_, m} -> m.rank == index end) -> {:error, :can_only_delete_empty_ranks, ""}
      true -> :ok
    end
  end

  defp unique_rank_name(guild, name) do
    lower = String.downcase(name)

    if Enum.any?(guild.ranks, fn {_, r} -> String.downcase(r.name) == lower end),
      do: {:error, :duplicate_rank_name, name},
      else: :ok
  end

  defp valid_rank_name(name), do: if(Rules.valid_rank_name?(name), do: :ok, else: {:error, :invalid_rank_name, name})

  ## Guild properties

  @doc "`MessageOfTheDay`."
  @spec motd(state(), integer(), integer(), String.t(), DateTime.t()) :: {state(), effects()}
  def motd(state, actor, gid, text, now) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- need(guild, actor, :message_of_the_day),
         true <- Rules.valid_motd?(text) || {:error, :invalid_message_of_the_day, ""} do
      guild = %{guild | motd: text}
      state = %{state | guilds: Map.put(state.guilds, gid, guild)}

      {state,
       [
         {:persist, {:data, gid, %{motd: text}}},
         {:guild, gid, %P.Motd{id: gid, text: text}},
         {:event, gid, %{type: 6, character_id: actor, at: now}}
       ]}
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :motd, reason, ref)
    end
  end

  @doc "`AdditionalInfo`: only the leader."
  @spec info(state(), integer(), integer(), String.t()) :: {state(), effects()}
  def info(state, actor, gid, text) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- need_leader(guild, actor),
         true <- Rules.valid_info?(text) || {:error, :invalid_guild_info, ""} do
      guild = %{guild | info: text}
      state = %{state | guilds: Map.put(state.guilds, gid, guild)}

      {state,
       [
         {:persist, {:data, gid, %{additional_info: text}}},
         {:guild, gid, %P.InfoMessage{id: gid, text: text}}
       ]}
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :info, reason, ref)
    end
  end

  @doc """
  `TaxUpdate`: set the guild flags a leader may change (taxes, recruiting).
  The client sends the whole new flag set (`Guild:SetFlags({bTax = ...})`).
  """
  @spec set_flags(state(), integer(), integer(), integer()) :: {state(), effects()}
  def set_flags(state, actor, gid, flags) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- need_leader(guild, actor) do
      settable = Types.settable_flags()
      new = (guild.flags &&& bnot(settable)) ||| (flags &&& settable)
      guild = %{guild | flags: new}
      state = %{state | guilds: Map.put(state.guilds, gid, guild)}

      {state,
       [
         {:persist, {:guild, gid, %{flags: new}}},
         {:guild, gid, %P.Flags{id: gid, flags: new}},
         {:log, :info, "[Guild] #{name_of(state, actor)} set the flags of #{guild.name} (#{gid}) to #{new}"}
       ]}
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :flags, reason, ref)
    end
  end

  @doc """
  `GuildRename`: the leader renames a guild a game master flagged for renaming
  (flag 8, the client's forced-rename prompt); the flag is cleared.
  """
  @spec rename(state(), integer(), integer(), String.t()) :: {state(), effects()}
  def rename(state, actor, gid, name) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- need_leader(guild, actor),
         :ok <- renamable(guild),
         :ok <- valid_guild_name(state, guild, name) do
      rename_guild(state, guild, name, name_of(state, actor), clear_flag: true)
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :rename, reason, ref)
    end
  end

  @doc "Rename a guild (leader after a forced rename, or a game master). Options: `clear_flag: true`."
  @spec rename_guild(state(), map(), String.t(), String.t(), keyword()) :: {state(), effects()}
  def rename_guild(state, guild, name, by, opts \\ []) do
    gid = guild.id
    flags = if opts[:clear_flag], do: guild.flags &&& bnot(Types.flag(:rename)), else: guild.flags
    old = guild.name
    guild = %{guild | name: name, flags: flags}

    state = %{
      state
      | guilds: Map.put(state.guilds, gid, guild),
        names:
          state.names
          |> Map.delete({guild.type, String.downcase(old)})
          |> Map.put({guild.type, String.downcase(name)}, gid)
    }

    {state,
     [
       {:persist, {:guild, gid, %{name: name, flags: flags}}},
       {:guild, gid, %P.Rename{id: gid, name: name}}
     ] ++
       if(flags != guild.flags or opts[:clear_flag], do: [{:guild, gid, %P.Flags{id: gid, flags: flags}}], else: []) ++
       [
         {:nameplates, gid},
         {:log, :info, "[Guild] #{inspect(old)} (#{gid}) renamed to #{inspect(name)} by #{by}"}
       ]}
  end

  defp renamable(guild),
    do: if((guild.flags &&& Types.flag(:rename)) != 0, do: :ok, else: {:error, :rename_not_available, ""})

  defp valid_guild_name(state, guild, name) do
    cond do
      not Rules.valid_name?(name) -> {:error, :invalid_guild_name, name}
      Map.get(state.names, {guild.type, String.downcase(name)}, guild.id) != guild.id -> {:error, :guild_name_unavailable, name}
      true -> :ok
    end
  end

  @doc "`BankTabRename`: rename a bank tab (tab index 0-based)."
  @spec rename_bank_tab(state(), integer(), integer(), integer(), String.t()) :: {state(), effects()}
  def rename_bank_tab(state, actor, gid, tab, name) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- need(guild, actor, :bank_tab_rename),
         :ok <- bank_guild(guild),
         :ok <- tab_exists(guild, tab),
         true <- Rules.valid_tab_name?(name) || {:error, :invalid_bank_tab_name, name} do
      names = guild.bank_tab_names |> pad(10) |> List.replace_at(tab, name)
      guild = %{guild | bank_tab_names: names}
      state = %{state | guilds: Map.put(state.guilds, gid, guild)}

      {state,
       [
         {:persist, {:data, gid, %{bank_tab_names: names}}},
         {:guild, gid, %P.BankTabRename{id: gid, names: names}}
       ]}
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :bank_tab_rename, reason, ref)
    end
  end

  defp pad(list, n), do: Enum.take(list ++ List.duplicate("", n), n)

  defp tab_exists(guild, tab) do
    if tab in 0..(View.bank_tabs(guild) - 1)//1, do: :ok, else: {:error, :not_a_bank_tab, ""}
  end

  defp bank_guild(%{type: 1}), do: :ok
  defp bank_guild(_), do: {:error, :no_bank, ""}

  @doc "`ClientGuildStandardModify` / `ClientGuildSetStandard`: change the holomark (costs influence)."
  @spec set_standard(state(), integer(), integer(), map(), DateTime.t()) :: {state(), effects()}
  def set_standard(state, actor, gid, standard, now) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- if(guild.type == 1, do: :ok, else: {:error, :not_a_guild, ""}),
         :ok <- need(guild, actor, :edit_holomark),
         :ok <- if(Rules.valid_standard?(standard), do: :ok, else: {:error, :invalid_standard, ""}),
         cost = Types.holomark_cost(),
         :ok <- if(guild.influence >= cost, do: :ok, else: {:error, :insufficient_influence, ""}) do
      new = %{background: standard.background.id, foreground: standard.foreground.id, scan_lines: standard.scan_lines.id}

      if new == guild.standard do
        {state, [{:send, actor, result(gid, :standard_changed, "")}]}
      else
        guild = %{guild | standard: new, influence: guild.influence - cost}
        state = %{state | guilds: Map.put(state.guilds, gid, guild)}

        {state,
         [
           {:persist, {:spend_influence, gid, cost}},
           {:persist,
            {:data, gid,
             %{background_part_id: new.background, foreground_part_id: new.foreground, scan_lines_part_id: new.scan_lines}}},
           {:guild, gid, %P.Standard{id: gid, standard: View.standard(guild)}},
           {:guild, gid, influence_packet(guild, now)},
           {:guild, gid, result(gid, :standard_changed, "")},
           {:holomark, gid}
         ]}
      end
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :set_standard, reason, ref)
    end
  end

  defp influence_packet(guild, now) do
    %P.InfluenceAndMoney{
      id: guild.id,
      influence: guild.influence,
      bonus_influence: Rules.influence_left(guild, now),
      money: guild.money,
      war_coins: guild.war_coins
    }
  end

  @doc "`SetNameplateAffiliation`: show this guild on the nameplate."
  @spec set_affiliation(state(), integer(), integer()) :: {state(), effects()}
  def set_affiliation(state, cid, gid) do
    with {:ok, _guild} <- member_guild(state, cid, gid) do
      if Map.get(state.affiliation, cid) == gid do
        {state, []}
      else
        {put_affiliation(state, cid, gid),
         [{:persist, {:affiliation, cid, gid}}, {:nameplate, cid}, {:send, cid, %P.NameplateChange{id: gid}}]}
      end
    else
      {:error, reason, ref} -> refuse(state, cid, gid, :affiliation, reason, ref)
    end
  end

  ## Perks and influence

  @doc """
  `PurchasePerk`: unlock a perk for its influence cost (rank with
  `SpendInfluence`; the perks it needs and its achievement come first).
  `completed` is the guild's completed achievement ids.
  """
  @spec purchase_perk(state(), integer(), integer(), integer(), [integer()], DateTime.t()) :: {state(), effects()}
  def purchase_perk(state, actor, gid, perk_id, completed, now) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- perk_guild(guild),
         :ok <- need(guild, actor, :spend_influence),
         :ok <- perk_purchasable(guild, perk_id, completed) do
      {:ok, perk} = BezgelorData.Store.get_guild_perk(perk_id)
      cost = Map.get(perk, :purchaseInfluenceCost, 0)

      guild = %{guild | influence: guild.influence - cost, perks: Map.put(guild.perks, perk_id, nil)}
      state = %{state | guilds: Map.put(state.guilds, gid, guild)}
      tab = Enum.find(Rules.tab_perks(), fn {_, id} -> id == perk_id end)

      {state,
       [
         {:persist, {:spend_influence, gid, cost}},
         {:persist, {:perk, gid, perk_id, %{unlocked_at: now, active_until: nil}}},
         {:guild, gid, %P.PerkUnlocked{id: gid, perk: perk_id}},
         {:guild, gid, influence_packet(guild, now)},
         {:event, gid, %{type: 1, character_id: perk_id, at: now}},
         {:log, :info, "[Guild] #{name_of(state, actor)} unlocked perk #{perk_id} for #{guild.name} (#{gid}) for #{cost} influence"},
         {:telemetry, [:bezgelor, :guild, :perk_unlocked], %{influence: cost}, %{perk: perk_id}}
       ] ++
         if(tab,
           do: [
             {:guild, gid, %P.BankTabCount{id: gid, count: Rules.bank_tab_count(guild.perks)}},
             {:guild, gid, %P.BankTabRename{id: gid, names: guild.bank_tab_names}}
           ],
           else: []
         )}
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :purchase_perk, reason, ref)
    end
  end

  @doc "Unlock a perk without its influence cost or prerequisites (a game master)."
  @spec admin_unlock_perk(state(), map(), integer(), String.t(), DateTime.t()) :: {state(), effects()}
  def admin_unlock_perk(state, guild, perk_id, by, now) do
    gid = guild.id

    if guild.type == 1 and BezgelorData.Store.get_guild_perk(perk_id) != :error and
         not Map.has_key?(guild.perks, perk_id) do
      guild = %{guild | perks: Map.put(guild.perks, perk_id, nil)}
      state = %{state | guilds: Map.put(state.guilds, gid, guild)}
      tab? = Enum.any?(Rules.tab_perks(), fn {_, id} -> id == perk_id end)

      {state,
       [
         {:persist, {:perk, gid, perk_id, %{unlocked_at: now, active_until: nil}}},
         {:guild, gid, %P.PerkUnlocked{id: gid, perk: perk_id}},
         {:event, gid, %{type: 1, character_id: perk_id, at: now}},
         {:log, :info, "[Guild] #{by} unlocked perk #{perk_id} for #{guild.name} (#{gid})"}
       ] ++
         if(tab?,
           do: [
             {:guild, gid, %P.BankTabCount{id: gid, count: Rules.bank_tab_count(guild.perks)}},
             {:guild, gid, %P.BankTabRename{id: gid, names: guild.bank_tab_names}}
           ],
           else: []
         )}
    else
      {state, []}
    end
  end

  defp perk_guild(%{type: 1}), do: :ok
  defp perk_guild(_), do: {:error, :not_a_guild, ""}

  defp perk_purchasable(guild, perk_id, completed) do
    case Rules.check_purchase(perk_id, guild.perks, completed, guild.influence) do
      :ok -> :ok
      {:error, :does_not_exist} -> {:error, :perk_does_not_exist, ""}
      {:error, :already_unlocked} -> {:error, :perk_is_already_unlocked, ""}
      {:error, :requires_perk} -> {:error, :requires_perk_purchase, ""}
      {:error, :requires_achievement} -> {:error, :requires_achievement, ""}
      {:error, :insufficient_influence} -> {:error, :insufficient_influence, ""}
    end
  end

  @doc """
  `ClientGuildPerkActivate`: activate an unlocked perk that has an activation
  cost for a day. Rank with `SpendInfluence`.
  """
  @spec activate_perk(state(), integer(), integer(), integer(), DateTime.t()) :: {state(), effects()}
  def activate_perk(state, actor, gid, perk_id, now) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- perk_guild(guild),
         :ok <- need(guild, actor, :spend_influence),
         {:ok, cost} <- perk_activatable(guild, perk_id, now) do
      until = DateTime.add(now, round(@perk_days * 86_400), :second)
      guild = %{guild | influence: guild.influence - cost, perks: Map.put(guild.perks, perk_id, until)}
      state = %{state | guilds: Map.put(state.guilds, gid, guild)}

      {state,
       [
         {:persist, {:spend_influence, gid, cost}},
         {:persist, {:perk, gid, perk_id, %{active_until: until}}},
         {:guild, gid, %P.PerkActivated{id: gid, perk: perk_id, days: @perk_days}},
         {:guild, gid, influence_packet(guild, now)},
         {:event, gid, %{type: 2, character_id: perk_id, at: now}},
         {:perk_buff, gid, perk_id, :on},
         {:log, :info, "[Guild] #{name_of(state, actor)} activated perk #{perk_id} of #{guild.name} (#{gid})"},
         {:telemetry, [:bezgelor, :guild, :perk_activated], %{influence: cost}, %{perk: perk_id}}
       ]}
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :activate_perk, reason, ref)
    end
  end

  defp perk_activatable(guild, perk_id, now) do
    with {:ok, perk} <- perk_row(perk_id),
         {:ok, active} <- fetch_unlocked(guild, perk_id) do
      cost = Map.get(perk, :activateInfluenceCost, 0)

      cond do
        cost <= 0 -> {:error, :perk_not_activateable, ""}
        active != nil and DateTime.compare(active, now) == :gt -> {:error, :perk_is_already_active, ""}
        guild.influence < cost -> {:error, :insufficient_influence, ""}
        true -> {:ok, cost}
      end
    end
  end

  defp perk_row(id) do
    case BezgelorData.Store.get_guild_perk(id) do
      {:ok, perk} -> {:ok, perk}
      :error -> {:error, :perk_does_not_exist, ""}
    end
  end

  defp fetch_unlocked(guild, id) do
    case Map.fetch(guild.perks, id) do
      {:ok, active} -> {:ok, active}
      :error -> {:error, :requires_perk_purchase, ""}
    end
  end

  @doc "End the perks whose day is over; the guild is told."
  @spec expire_perks(state(), DateTime.t()) :: {state(), effects()}
  def expire_perks(state, now) do
    Enum.reduce(state.guilds, {state, []}, fn {gid, guild}, {st, acc} ->
      ended = for {id, until} <- guild.perks, until != nil, DateTime.compare(until, now) != :gt, do: id

      if ended == [] do
        {st, acc}
      else
        perks = Enum.reduce(ended, guild.perks, &Map.put(&2, &1, nil))
        st = %{st | guilds: Map.put(st.guilds, gid, %{guild | perks: perks})}

        effects =
          Enum.flat_map(ended, fn id ->
            [
              {:persist, {:perk, gid, id, %{active_until: nil}}},
              {:guild, gid, %P.PerkDeactivated{id: gid, perk: id}},
              {:perk_buff, gid, id, :off}
            ]
          end)

        {st, acc ++ effects}
      end
    end)
  end

  @doc """
  Earn influence (from experience members gain in a guild group): `amount` is added until the
  guild has earned the day's allowance (`Types.daily_bonus/0`) or holds the most it can
  (`Types.influence_cap/0`); the rest is lost. The allowance left is `bonus_influence`, that of
  the day `bonus_day`: the client's "bonus influence remaining".
  """
  @spec add_influence(state(), integer(), integer(), DateTime.t()) :: {state(), effects()}
  def add_influence(state, gid, amount, now) do
    case state.guilds[gid] do
      nil ->
        {state, []}

      %{type: 1} = guild when amount > 0 ->
        today = Rules.influence_day(now)
        left = Rules.influence_left(guild, now)
        gained = amount |> min(left) |> min(Types.influence_cap() - guild.influence)

        if gained > 0 do
          day = %{bonus_influence: left - gained, bonus_day: today}
          guild = Map.merge(guild, Map.put(day, :influence, guild.influence + gained))
          state = %{state | guilds: Map.put(state.guilds, gid, guild)}

          {state, achievement_effects} = member_probes(state, gid, [{:influence, 1, 0, gained}], now)

          {state,
           [
             {:persist, {:add_influence, gid, gained, Types.influence_cap()}},
             {:persist, {:data, gid, day}},
             {:guild, gid, influence_packet(guild, now)}
           ] ++ achievement_effects}
        else
          {state, []}
        end

      _ ->
        {state, []}
    end
  end

  @doc """
  Is `cid` in a guild group: does its group (`party`, character ids, itself included) hold two or
  more members of `guild` who are online? Others in the group neither help nor hinder.
  """
  @spec guild_party?(state(), map(), integer(), [integer()]) :: boolean()
  def guild_party?(state, guild, cid, party) do
    here? = &(Map.has_key?(guild.members, &1) and MapSet.member?(state.online, &1))
    here?.(cid) and Enum.any?(party, &(&1 != cid and here?.(&1)))
  end

  @doc """
  What members do advances the guild's own achievements (Achievement.tbl flag
  4): `probes` are the achievement probes of a member's event
  (`BezgelorWorld.Progress.Engine.probes/1`); only guilds (type 1) have them.
  Progress is saved, told to the guild as `ServerAchievementUpdate`, and a
  completion is news in the event log. Prerequisites (the faction) are judged
  with the leader's facts: in a guild of both factions the leader's faction
  decides which faction's achievements the guild can earn (Guild: Exile Nemesis
  for a Dominion leader), whoever's deed advanced it, and a new leader of the
  other faction changes that from then on. `member` has the facts of the member's own event: the run it
  is in (`Progress.Engine.run_facts/1`) and whether its group is of the guild alone (`guild_group?/2`).
  """
  @spec member_probes(state(), integer(), [tuple()], DateTime.t(), map()) :: {state(), effects()}
  def member_probes(state, gid, probes, now, member \\ %{}) do
    case state.guilds[gid] do
      %{type: 1} = guild ->
        facts = Map.get(state.chars, guild.leader_id, %{})

        # The guild's own achievements are judged with the leader's facts; the completed ids
        # are the guild's (already earned), so a check on them passes. The facts name
        # `:path` and `:faction`, which Unit.player_facts reads from `:active_path`/`:faction_id`.
        unit =
          Unit.player_facts(facts, %{
            path: Map.get(facts, :path),
            faction: Map.get(facts, :faction),
            achievements: MapSet.new(for({id, %{completed_at: %DateTime{}}} <- guild.achievements, do: id)),
            titles: MapSet.new()
          })
          |> Map.merge(member)

        meets? = fn prerequisite_id -> Prerequisite.met?(prerequisite_id, unit) end

        {ach, changes} = Achievements.apply_probes(%{rows: guild.achievements}, probes, meets?, now, :guild)
        guild_achieved(state, guild, ach.rows, changes)

      _ ->
        {state, []}
    end
  end

  @doc "Is a group of these characters (none: no group) one of the guild's members alone?"
  @spec guild_group?(map(), [integer()]) :: boolean()
  def guild_group?(guild, characters),
    do: characters != [] and Enum.all?(characters, &Map.has_key?(guild.members, &1))

  defp guild_achieved(state, _guild, _rows, []), do: {state, []}

  defp guild_achieved(state, guild, rows, changes) do
    guild = %{guild | achievements: rows}
    gid = guild.id

    effects =
      Enum.flat_map(changes, fn change ->
        [
          {:persist,
           {:achievement, gid, change.id,
            %{data0: change.row.data0, data1: change.row.data1, completed_at: change.row.completed_at}}}
        ] ++
          if change.completed? do
            [
              {:event, gid, %{type: 0, character_id: change.id, at: change.row.completed_at}},
              {:log, :info, "[Guild] #{guild.name} (#{gid}) completed guild achievement #{change.id}"},
              {:telemetry, [:bezgelor, :guild, :achievement], %{points: change.def.points}, %{achievement: change.id}}
            ]
          else
            []
          end
      end)

    entries = Achievements.client_entries(%{rows: rows}, Enum.map(changes, & &1.id))
    update = {:guild, gid, %ServerAchievementUpdate{achievements: entries}}
    effects = if entries == [], do: effects, else: effects ++ [update]

    {%{state | guilds: Map.put(state.guilds, gid, guild)}, effects}
  end

  @doc "The bank's money or a member's withdrawals changed (a bank operation ran): refresh the cache and tell the guild."
  @spec bank_changed(state(), integer(), map(), DateTime.t()) :: {state(), effects()}
  def bank_changed(state, gid, change, now) do
    case state.guilds[gid] do
      nil ->
        {state, []}

      guild ->
        guild = if change[:money], do: %{guild | money: change.money}, else: guild

        guild =
          case change[:member] do
            {cid, withdraw} when is_map_key(guild.members, cid) -> put_in(guild.members[cid].withdraw, withdraw)
            _ -> guild
          end

        state = %{state | guilds: Map.put(state.guilds, gid, guild)}
        effects = if change[:money], do: [{:guild, gid, influence_packet(guild, now)}], else: []

        effects =
          case change[:member] do
            {cid, w} ->
              effects ++ [{:send, cid, %P.BankWithdraw{id: gid, withdraw: %{money: w.money, tabs: w.tabs, repair: w.repair}}}]

            _ ->
              effects
          end

        {state, effects}
    end
  end

  ## Recruitment

  @doc "`RecruitmentDescription`, `RecruitmentMinLevel`, `GuildClassification`, `RecruitmentDemand`."
  @spec recruitment(state(), integer(), integer(), atom(), term()) :: {state(), effects()}
  def recruitment(state, actor, gid, what, value) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- recruiter(guild, actor) do
      recruit_apply(state, guild, what, value)
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :recruitment, reason, ref)
    end
  end

  # The leader and the ranks that may invite recruit (the Lua flag `bRecruit` is Invite).
  defp recruiter(guild, actor), do: need(guild, actor, :invite)

  defp recruit_apply(state, guild, :description, text) do
    if Rules.valid_description?(text) do
      commit_recruit(state, guild, %{recruit_description: text}, %P.RecruitmentGuildDescription{id: guild.id, text: text})
    else
      {state, []}
    end
  end

  defp recruit_apply(state, guild, :min_level, level) do
    level = level |> max(0) |> min(50)
    commit_recruit(state, guild, %{recruit_min_level: level}, %P.RecruitmentGuildMinLevel{id: guild.id, level: level})
  end

  defp recruit_apply(state, guild, :classification, value) when value in 0..5 do
    commit_recruit(state, guild, %{classification: value}, %P.Classification{id: guild.id, classification: value})
  end

  defp recruit_apply(state, guild, :demand, {class, role, level}) when level in 0..3 do
    index = demand_index(class, role)

    if index do
      demands = guild.recruit_demands |> pad_demands() |> List.replace_at(index, level)
      map = demand_map(demands)
      commit_recruit(state, guild, %{recruit_demands: demands}, %P.RecruitmentGuildDemands{id: guild.id, demands: map})
    else
      {state, []}
    end
  end

  defp recruit_apply(state, _guild, _what, _value), do: {state, []}

  defp commit_recruit(state, guild, attrs, packet) do
    new = Map.merge(guild, attrs)
    state = %{state | guilds: Map.put(state.guilds, guild.id, new)}
    {state, [{:persist, {:data, guild.id, attrs}}, {:guild, guild.id, packet}]}
  end

  defp demand_index(class, role) do
    pos = Enum.find_index(BezgelorProtocol.Packets.World.Guild.demand_classes(), &(&1 == class))
    if pos && role in [0, 1], do: pos * 2 + role, else: nil
  end

  defp pad_demands(list), do: Enum.take(list ++ List.duplicate(0, 12), 12)

  @doc "The demands list as the packet map `%{{class, :assault | :support} => level}`."
  def demand_map(demands) do
    classes = BezgelorProtocol.Packets.World.Guild.demand_classes()

    for {class, i} <- Enum.with_index(classes), {role, j} <- [{:assault, 0}, {:support, 1}], into: %{} do
      {{class, role}, Enum.at(pad_demands(demands), i * 2 + j)}
    end
  end

  @doc "`SetMyRecruitmentAvailability`: a member says whether they take recruitment contacts."
  @spec availability(state(), integer(), integer(), integer()) :: {state(), effects()}
  def availability(state, cid, gid, value) do
    with {:ok, guild} <- member_guild(state, cid, gid) do
      value = if value == 0, do: 0, else: 4
      guild = put_in(guild.members[cid].recruitment, value)
      state = %{state | guilds: Map.put(state.guilds, gid, guild)}

      {state,
       [
         {:persist, {:member, gid, cid, %{recruitment_availability: value}}},
         {:send, cid, %P.RecruitmentAvailability{id: gid, availability: value}}
       ]}
    else
      {:error, reason, ref} -> refuse(state, cid, gid, :availability, reason, ref)
    end
  end

  ## Elections

  @doc """
  `NominateOrVote` (the client's `Guild:Nominate(name)` and `Guild:Vote(name)`
  both send it): a rank with `Vote` nominates a member for leader, then the
  ranks with `Vote` vote for the same name. Designed (NexusForever has none):
  one vote at a time, open for 24 hours, a new one only 7 days after the last
  ended; it passes when more than half of the members with the `Vote` permission
  have voted for the candidate (the nominator counts), and the candidate
  becomes leader. Nothing starts or counts while the leader is online and
  active... the leader may always hand over with `MakeLeader` instead.
  """
  @spec nominate_or_vote(state(), integer(), integer(), String.t(), DateTime.t()) :: {state(), effects()}
  def nominate_or_vote(state, actor, gid, name, now) do
    with {:ok, guild} <- member_guild(state, actor, gid),
         :ok <- need(guild, actor, :vote),
         {:ok, {candidate, _}} <- target_member(state, guild, name),
         :ok <- not_the_leader(guild, candidate, state) do
      election = expire_election(guild.election, now)

      case election do
        nil -> start_election(state, guild, actor, candidate, now)
        %{candidate: ^candidate} = election -> cast_vote(state, guild, election, actor, now)
        _other -> refuse(state, actor, gid, :vote, :vote_already_in_progress, name)
      end
    else
      {:error, reason, ref} -> refuse(state, actor, gid, :vote, reason, ref)
    end
  end

  defp expire_election(nil, _now), do: nil

  defp expire_election(election, now),
    do: if(DateTime.compare(now, election.ends_at) == :lt, do: election, else: nil)

  defp start_election(state, guild, actor, candidate, now) do
    gid = guild.id

    if guild.last_vote_at && DateTime.diff(now, guild.last_vote_at, :second) < @vote_cooldown_seconds do
      refuse(state, actor, gid, :vote, :vote_too_recent_to_have_another, "")
    else
      election = %{
        candidate: candidate,
        started_by: actor,
        ends_at: DateTime.add(now, @vote_seconds, :second),
        votes: MapSet.new([actor])
      }

      guild = %{guild | election: election}
      state = %{state | guilds: Map.put(state.guilds, gid, guild)}
      name = name_of(state, candidate)

      {state, effects} = tally(state, guild, now)

      {state,
       [{:guild, gid, result(gid, :vote_started, name)}, {:send, actor, result(gid, :voted, name)} | effects]}
    end
  end

  defp cast_vote(state, guild, election, actor, now) do
    gid = guild.id
    name = name_of(state, election.candidate)

    if MapSet.member?(election.votes, actor) do
      refuse(state, actor, gid, :vote, :already_cast_a_vote, name)
    else
      election = %{election | votes: MapSet.put(election.votes, actor)}
      guild = %{guild | election: election}
      state = %{state | guilds: Map.put(state.guilds, gid, guild)}
      {state, effects} = tally(state, guild, now)
      {state, [{:send, actor, result(gid, :voted, name)} | effects]}
    end
  end

  # More than half of the voters have voted for the candidate: they lead.
  defp tally(state, guild, now) do
    election = guild.election

    voters =
      for {cid, _} <- guild.members, can?(guild, cid, :vote), do: cid

    yes = Enum.count(voters, &MapSet.member?(election.votes, &1))

    if yes * 2 > length(voters) and Map.has_key?(guild.members, election.candidate) do
      guild = %{guild | election: nil, last_vote_at: now}
      state = %{state | guilds: Map.put(state.guilds, guild.id, guild)}
      name = name_of(state, election.candidate)
      {state, effects} = transfer_leadership(state, guild, election.candidate, "a vote", now)
      {state, [{:guild, guild.id, result(guild.id, :vote_passed, name)} | effects]}
    else
      {state, []}
    end
  end

  ## Shared checks

  # `actor` is a member of the guild `gid`.
  defp member_guild(state, cid, gid) do
    case state.guilds[gid] do
      nil -> {:error, :not_a_guild, ""}
      guild -> if Map.has_key?(guild.members, cid), do: {:ok, guild}, else: {:error, :not_in_that_guild, ""}
    end
  end

  defp need(guild, cid, permission, failure \\ :rank_lacks_sufficient_permissions),
    do: if(can?(guild, cid, permission), do: :ok, else: {:error, failure, ""})

  defp need_leader(guild, cid),
    do: if(guild.members[cid].rank == 0, do: :ok, else: {:error, :rank_lacks_sufficient_permissions, ""})

  defp target_member(state, guild, name) do
    case find_member(state, guild, name) do
      {cid, member} -> {:ok, {cid, member}}
      nil -> {:error, :character_not_in_your_guild, name}
    end
  end

  # The actor's rank index is lower (higher) than `rank`.
  defp outranks(guild, actor, rank, failure),
    do: if(guild.members[actor].rank < rank, do: :ok, else: {:error, failure, ""})

  defp leader_cannot_leave(guild, cid),
    do: if(guild.members[cid].rank == 0, do: {:error, :guildmaster_cannot_leave_guild, ""}, else: :ok)

  defp not_the_leader(guild, cid, state),
    do: if(guild.members[cid].rank == 0, do: {:error, :member_already_guild_master, name_of(state, cid)}, else: :ok)

  defp online_target(nil), do: {:error, :unknown_character, ""}
  defp online_target(target), do: {:ok, target}

  defp not_member(guild, target),
    do: if(Map.has_key?(guild.members, target.character_id), do: {:error, :already_a_member, Map.get(target, :name, "")}, else: :ok)

  # The client's sentence names who can't be invited: "Can't invite $1n. The $2n has too many
  # members." (text 470457).
  defp guild_has_room(guild, name),
    do: if(map_size(guild.members) >= Types.max_members(guild.type), do: {:error, :cannot_invite_guild_full, name}, else: :ok)

  defp same_faction(state, guild, actor, target) do
    cond do
      not Types.faction_locked?(guild.type) -> :ok
      get_in(state.chars, [actor, :faction]) == Map.get(target, :faction) -> :ok
      true -> {:error, :privilege_restricted, Map.get(target, :name, "")}
    end
  end

  defp target_can_join(state, guild, target) do
    count = Enum.count(guilds_of(state, target.character_id), &(&1.type == guild.type))

    if count >= Types.max_per_character(guild.type),
      do: {:error, :character_cannot_join_more_guilds, Map.get(target, :name, "")},
      else: :ok
  end

  defp no_invite_pending(state, target),
    do: if(Map.has_key?(state.invites, target.character_id), do: {:error, :character_already_has_a_guild_invite, target.name}, else: :ok)

  ## Results

  defp result(gid, atom, name, reference \\ 0),
    do: %P.Result{id: gid, reference_id: reference, target_name: name, result: Result.code(atom)}

  defp refuse(state, cid, gid, op, reason, ref) do
    {state,
     [
       {:send, cid, result(gid, reason, to_string(ref))},
       {:log, :warning, "[Guild] #{op} refused for #{name_of(state, cid)} (#{cid}) in guild #{gid}: #{reason}"},
       {:telemetry, [:bezgelor, :guild, :refused], %{count: 1}, %{op: op, reason: reason}}
     ]}
  end

  defp member_change(state, guild, cid, now) do
    %P.MemberChange{
      id: guild.id,
      member: View.member(guild, state.chars, state.online, cid, now),
      member_count: map_size(guild.members),
      online_count: View.online_count(guild, state.online)
    }
  end

  @doc "The roster packet of a guild."
  @spec roster(state(), map(), DateTime.t()) :: struct()
  def roster(state, guild, now),
    do: %P.Roster{id: guild.id, members: View.members(guild, state.chars, state.online, now), done: true}
end
