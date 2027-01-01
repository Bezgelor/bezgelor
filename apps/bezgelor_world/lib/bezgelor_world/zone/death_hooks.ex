defmodule BezgelorWorld.Zone.DeathHooks do
  @moduledoc """
  What the zone instance does when a player dies and picks how to come back
  (the rules: `BezgelorWorld.Death`; places: `BezgelorWorld.HoloCrypt`). One call
  per event, like `BezgelorWorld.Zone.ServiceHooks`:

    * `died/3`: the player died (its corpse lies where it fell); open its death record, send the
      dialog (ServerResurrectionShow: countdown, Wake Here cost and cooldown,
      auto-release timer, the options), start the auto-release timer and show
      the Death tutorial (Tutorial 289: "You have died! ... revive at a nearby
      holo-crypt or pay a fine to revive here"). The Stuck window's death
      (`:stuck_death` on the player, `BezgelorWorld.Zone.UnstuckHooks`) is a way
      out: its record offers only `Death.way_out_options/1`, so no choice, and
      no other player's resurrection, wakes it where it fell;
    * `resurrect/4`: ClientResurrectAccept. The choice is checked
      (`Death.check/4`) and paid for; a refused choice sends the dialog again,
      because the client closes it as soon as a button is pressed (Death.lua
      `OnResurrectHere`). A choice that costs something is stored beside the zone
      (`BezgelorWorld.Zone.PendingSaves`): the player lies there until it is paid;
    * `info/3`: the auto-release timer fired: the player wakes at the nearest
      Holo-Crypt;
    * `resurrect_other/3`: ClientResurrectRequest: the player casts its class's
      resurrection spell at its dead target (NexusForever
      `ResurrectionManager.Resurrect(uint)`);
    * `rez_request/4`: that spell's Resurrect effect landed: the dead player is
      told (ServerResurrectRequest, ServerResurrectionUpdate) and may accept;
    * `left/2`: the player left the zone.

  Records live in `state.death` (per player guid). The zone's `revive` (health,
  death state, ghost and control) is passed in as a function; the Holo-Crypt
  and Exit Instance moves are the ordinary teleport (the connection's
  `{:teleport_to, ...}` and `Instances.exit_instance/2`), sent after the revive
  so the connection no longer controls a ghost.
  """

  require Logger

  alias BezgelorProtocol.{Connection, PacketWriter}

  alias BezgelorProtocol.Packets.World.{
    ServerResurrectRequest,
    ServerResurrectionShow,
    ServerResurrectionUpdate
  }

  alias Bezgelor.Hooks
  alias Bezgelor.Hooks.PlayerDeath
  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.BugReport.Context
  alias BezgelorWorld.{Death, HoloCrypt, Stuck}
  alias BezgelorWorld.Group.Manager, as: GroupManager
  alias BezgelorWorld.Ability.Wallet
  alias BezgelorWorld.Account.Currencies
  alias BezgelorWorld.Zone.{PendingSaves, PublicEvents, TeleporterHooks}

  # The death tutorial (Tutorial 289, TutorialPage 226, LocalizedText 439062).
  @death_tutorial 289

  # The class resurrection spells ("<Class> - Resuscitate / Resurrect / Awaken -
  # Class Res", Spell4; Class: 1 Warrior, 2 Engineer, 3 Esper, 4 Medic,
  # 5 Stalker, 7 Spellslinger). NexusForever's ResurrectionManager.Resurrect(uint)
  # lists the first four and gives the Esper and the Spellslinger the Medic's;
  # the client tables have their own (32935, 39079).
  @rez_spells %{1 => 42_839, 2 => 42_838, 3 => 32_935, 4 => 30_330, 5 => 42_840, 7 => 39_079}
  @rez_spell_default 30_330
  # How far a player may stand from the corpse to resurrect it (the spells'
  # range is checked by the cast; this only stops a request across the map).
  @rez_reach 40.0

  # How often an auto-release held back by the group's fight asks again.
  @force_retry_ms 5_000

  @type revive :: (map(), non_neg_integer(), atom(), float() -> map())

  # -- dying ----------------------------------------------------------------------

  @doc "Player `guid` died; it controls ghost unit `ghost_guid`, 0 when it stays its corpse (the default)."
  @spec died(map(), non_neg_integer(), non_neg_integer()) :: map()
  def died(state, guid, ghost_guid) do
    case state.player_info[guid] do
      %{character: character} = info ->
        way_out? = Map.get(info, :stuck_death) == true
        place = Death.place(state.zone_id)
        values = Death.values()
        now = now()
        cooldown_left = cooldown_left(character, place)
        countdown = if place == :pvp, do: 0, else: values.countdown_ms
        force_ms = if place == :pvp, do: 0, else: values.force_rez_ms

        cost =
          if place == :open and not way_out?,
            do: Death.wake_here_cost(Map.get(character, :level, 1)),
            else: 0

        token = make_ref()

        if force_ms > 0, do: Process.send_after(self(), {:death, {:force, guid, token}}, force_ms)

        record = %{
          place: place,
          ghost_guid: ghost_guid,
          options:
            if(way_out?,
              do: Death.way_out_options(place),
              else: Death.options(place, cooldown_left, false)
            ),
          way_out: way_out?,
          countdown_until: now + countdown,
          force_at: if(force_ms > 0, do: now + force_ms),
          token: token,
          cost: cost,
          caster_request: nil
        }

        state = put_record(state, guid, record)
        send_show(state, guid, record, cooldown_left)

        if place != :pvp and is_integer(Map.get(character, :id)) do
          cid = character.id
          Task.start(fn -> safely(fn -> BezgelorWorld.Tutorials.send_tutorial(cid, @death_tutorial) end) end)
        end

        Logger.info(
          "[Death] #{character_name(info)} died in world #{state.zone_id} (#{place}); options 0x#{Integer.to_string(record.options, 16)}, " <>
            "countdown #{countdown} ms, Wake Here #{cost} copper, cooldown #{cooldown_left} ms, auto-release #{force_ms} ms",
          character_id: Map.get(character, :id)
        )

        :telemetry.execute([:bezgelor, :death, :died], %{count: 1}, %{
          world_id: state.zone_id,
          place: place,
          mode: Death.mode()
        })

        state

      _ ->
        state
    end
  end

  @doc """
  The death of player `guid` as the server modules are told of it (`Bezgelor.Hooks.PlayerDeath`), after they changed it
  (the hook `player_death`), and sent to those that only want to know (the event of the same name). Nil without a module
  on either. `attacker` is the unit that did it, `:falling` or nil.
  """
  @spec for_modules(map(), non_neg_integer(), non_neg_integer() | :falling | nil) :: PlayerDeath.t() | nil
  def for_modules(state, guid, attacker) do
    with true <- Hooks.any?(:player_death) or Hooks.event?(:player_death),
         %{character: %{id: id} = character} = info when is_integer(id) <- state.player_info[guid] do
      {cause, killer} = cause(state, info, attacker)
      entity = state.entities[guid]

      death = %PlayerDeath{
        character_id: id,
        name: character_name(info),
        level: Map.get(character, :level) || 1,
        realm_id: BezgelorCore.Realm.id(),
        place: Death.place(state.zone_id),
        world_id: state.zone_id,
        zone_id: (entity && entity.zone_id) || Map.get(character, :world_zone_id),
        killer: killer,
        cause: cause
      }

      death = Hooks.filter(:player_death, death, %{realm_id: death.realm_id, character_id: id})
      Hooks.emit(:player_death, death)
      death
    else
      _ -> nil
    end
  end

  # (A duel ends at 1 health: no death comes of it.)
  defp cause(_state, %{stuck_death: true}, _attacker), do: {:stuck, nil}
  defp cause(_state, %{gm_death: true}, _attacker), do: {:gm, nil}
  defp cause(_state, _info, :falling), do: {:fall, nil}

  defp cause(state, _info, attacker) when is_integer(attacker) do
    case state.player_info[attacker] || creature(state, attacker) do
      %{character: %{id: id} = character} ->
        {:player, %{type: :player, name: Map.get(character, :name), character_id: id, creature_id: nil}}

      %Entity{creature_id: creature_id, name: name} ->
        name = if name in [nil, ""], do: safely(fn -> Context.creature_name(creature_id) end), else: name
        {:creature, %{type: :creature, name: name, character_id: nil, creature_id: creature_id}}

      _ ->
        {:unknown, nil}
    end
  end

  defp cause(_state, _info, _attacker), do: {:unknown, nil}

  defp creature(state, guid) do
    case get_in(state, [:zone_creatures, Access.key(:creatures), guid]) do
      %{entity: %Entity{} = entity} -> entity
      _ -> nil
    end
  end

  # -- choosing ---------------------------------------------------------------------

  @doc """
  ClientResurrectAccept: player `guid` picked ResurrectionType `rez_type`.
  `revive.(state, guid, method, health_fraction)` brings it back where it lies.
  """
  @spec resurrect(map(), non_neg_integer(), non_neg_integer() | atom(), revive()) :: map()
  def resurrect(state, guid, rez_type, revive) do
    case {state.player_info[guid], record(state, guid)} do
      {%{ghost: %{}} = info, %{} = record} ->
        option = if is_atom(rez_type), do: rez_type, else: Death.option(rez_type)
        cooldown_left = cooldown_left(info.character, record.place)

        # What is paid beside the zone is looked up there too.
        credits =
          cond do
            option != :wake_here or record.cost == 0 -> 0
            beside?(info.character) -> record.cost
            true -> credits(info.character)
          end

        p = %{cooldown_left_ms: cooldown_left, credits: credits, cost: record.cost, group_in_combat?: group_in_combat?(state, guid, info)}

        case Death.check(option, record, now(), p) do
          :ok -> take(state, guid, info, record, option, revive)
          {:error, reason} -> refuse(state, guid, info, record, option, reason, cooldown_left)
        end

      # Dead without a record (its character could not be read when it died): Wake Here as before.
      {%{ghost: %{}}, nil} ->
        revive.(state, guid, :wake_here, Death.values().wake_here_health)

      _ ->
        state
    end
  end

  # Is a member of the player's group in combat in this zone instance (not the player itself)?
  defp group_in_combat?(state, guid, %{character: %{id: cid}}) when is_integer(cid) do
    Enum.any?(GroupManager.members(cid), fn member ->
      member_guid = EntityId.player(member)
      member_guid != guid and MapSet.member?(state.players_in_combat, member_guid)
    end)
  end

  defp group_in_combat?(_state, _guid, _info), do: false

  # A battleground's Wake Here is its respawn: the open world's cooldown does not apply there.
  defp cooldown_left(_character, :pvp), do: 0
  defp cooldown_left(character, _place), do: Death.cooldown_left_ms(Map.get(character, :wake_here_ready_at), DateTime.utc_now())

  defp take(state, guid, info, record, option, revive) when option in [:wake_here, :wake_here_token] do
    free? = option == :wake_here and record.cost == 0

    if not free? and beside?(info.character),
      do: pay_beside(state, guid, info, record, option, revive),
      else: pay(state, guid, info, record, option, revive)
  end

  defp take(state, guid, info, record, :holocrypt, revive), do: holocrypt(state, guid, info, record, revive, :chosen)

  defp take(state, guid, info, record, :exit_instance, revive) do
    state = finish(state, guid, record, :exit_instance, revive, 1.0, %{})
    ref = make_ref()
    send(info.connection, {:run, self(), ref, &BezgelorWorld.Instances.exit_instance(&1, :death)})
    state
  end

  defp take(state, guid, _info, %{caster_request: request} = record, :caster, revive),
    do: finish(state, guid, record, :caster, revive, request.fraction, %{caster: request.caster})

  # -- paying beside the zone ---------------------------------------------------------

  defp beside?(%{id: id}), do: Wallet.stored?() and PendingSaves.available?(id)
  defp beside?(_character), do: false

  # The price and, for Wake Here, its cooldown in one transaction of the character's writer. The player wakes
  # once it is stored. Meanwhile the zone goes on, and their other choices and the auto-release wait.
  defp pay_beside(state, guid, info, record, option, revive) do
    character = Map.take(info.character, [:id, :account_id])
    cost = if option == :wake_here, do: record.cost, else: Death.token_cost()

    work = fn -> {:ok, Bezgelor.Events.hold(fn -> payment(option, character, cost) end)} end

    PendingSaves.start(state, guid, character.id, "#{option} of #{cost}", work, fn state, answer ->
      paid(state, guid, record, option, cost, revive, answer)
    end)
  end

  # On the writer. A refusal leaves the transaction whole: nothing was written, and it is not tried again.
  defp payment(:wake_here, character, cost) do
    with {:ok, packets} <- Wallet.pay(character.id, cost) do
      cooldown = Death.values().wake_here_cooldown_ms.(tier(character))
      ready_at = DateTime.add(DateTime.utc_now(), cooldown, :millisecond)
      :ok = BezgelorDb.CharacterServices.set_wake_here_ready_at(character.id, ready_at)
      {:ok, packets, %{ready_at: ready_at, cooldown_ms: cooldown}}
    end
  end

  defp payment(:wake_here_token, %{account_id: account_id}, cost) when is_integer(account_id) do
    token = Currencies.service_token()

    if Currencies.can_afford?(account_id, token, cost) do
      {:ok, _balance, packets} = Currencies.spend(account_id, token, cost, "wake_here")
      {:ok, packets, %{}}
    else
      {:error, :insufficient_funds}
    end
  end

  defp payment(:wake_here_token, _character, _cost), do: {:error, :no_account}

  defp paid(state, guid, record, option, cost, revive, answer) do
    case {state.player_info[guid], answer} do
      {nil, _} ->
        state

      {info, {:ok, {:ok, packets, extra}}} ->
        Enum.each(packets, &send_struct(info.connection, &1))
        state = if ready_at = extra[:ready_at], do: start_cooldown(state, guid, info, ready_at), else: state

        details =
          if option == :wake_here, do: %{cost: cost, cooldown_ms: extra.cooldown_ms}, else: %{tokens: cost}

        if still_dead?(state, guid, record) do
          finish(state, guid, record, option, revive, Death.values().wake_here_health, details)
        else
          Logger.error("[Death] #{character_name(info)} paid for #{option} and was awake already", character_id: cid(info))
          state
        end

      {info, {_, failure}} ->
        reason = with {:error, reason} when is_atom(reason) <- failure, do: reason, else: (_ -> :unavailable)

        if still_dead?(state, guid, record),
          do: refuse(state, guid, info, record(state, guid), option, reason, cooldown_left(info.character, record.place)),
          else: state
    end
  end

  defp still_dead?(state, guid, %{token: token}),
    do: match?(%{ghost: %{}}, state.player_info[guid]) and match?(%{token: ^token}, record(state, guid))

  defp start_cooldown(state, guid, info, ready_at) do
    # The connection's copy too: the next zone the player enters reads it.
    send(info.connection, {:run, self(), make_ref(), &session_cooldown(&1, ready_at)})
    update_character(state, guid, &Map.put(&1, :wake_here_ready_at, ready_at))
  end

  # -- paying in the zone (nothing to pay, or without a writer) ------------------------

  defp pay(state, guid, info, record, :wake_here, revive) do
    character = info.character

    case charge(character, record.cost) do
      {:ok, packets} when record.place == :pvp ->
        Enum.each(packets, &send_struct(info.connection, &1))
        finish(state, guid, record, :wake_here, revive, Death.values().wake_here_health, %{})

      {:ok, packets} ->
        Enum.each(packets, &send_struct(info.connection, &1))
        tier = tier(character)
        cooldown = Death.values().wake_here_cooldown_ms.(tier)
        ready_at = DateTime.add(DateTime.utc_now(), cooldown, :millisecond)
        persist_cooldown(character, ready_at)
        state = start_cooldown(state, guid, info, ready_at)
        finish(state, guid, record, :wake_here, revive, Death.values().wake_here_health, %{cost: record.cost, cooldown_ms: cooldown})

      {:error, reason} ->
        refuse(state, guid, info, record, :wake_here, reason, 0)
    end
  end

  defp pay(state, guid, info, record, :wake_here_token, revive) do
    character = info.character
    cost = Death.token_cost()

    case spend_tokens(character, cost) do
      {:ok, packets} ->
        Enum.each(packets, &send_struct(info.connection, &1))
        finish(state, guid, record, :wake_here_token, revive, Death.values().wake_here_health, %{tokens: cost})

      {:error, reason} ->
        cooldown_left = Death.cooldown_left_ms(Map.get(character, :wake_here_ready_at), DateTime.utc_now())
        refuse(state, guid, info, record, :wake_here_token, reason, cooldown_left)
    end
  end

  # Holo-Crypt: back at the nearest one (BezgelorWorld.HoloCrypt), else the
  # /c stuck places (bind point, zone entry).
  defp holocrypt(state, guid, info, record, revive, how) do
    location = holo_destination(state, guid, info)
    state = finish(state, guid, record, :holocrypt, revive, Death.values().holocrypt_health, %{forced: how == :forced, to: location && location.position})

    if location do
      # The full world change, also within the same world: the in-place move
      # (ServerLoadingScreen) right after the wake crashed the real client
      # (docs/research/2026-10-14-death-ghost-and-holocrypt-wake.md).
      send(info.connection, {:teleport_to, Map.merge(location, %{source: :holocrypt, world_change: true})})
    else
      Logger.warning("[Death] #{character_name(info)}: no Holo-Crypt in world #{state.zone_id}; woke where they fell")
    end

    state
  end

  defp holo_destination(state, guid, info) do
    entity = state.entities[guid]
    position = (entity && entity.position) || {0.0, 0.0, 0.0}
    faction = Map.get(info.character, :faction_id)
    ctx = %{world_id: state.zone_id, position: position, faction_id: faction}

    found =
      if BezgelorWorld.Instances.Rules.instanced?(state.zone_id) do
        objectives = PublicEvents.unit_view(state, guid).public_event_objectives
        TeleporterHooks.escape_checkpoint(state, guid) ||
          HoloCrypt.instance(ctx, fn id -> Map.get(objectives, id) == 2 end)
      else
        HoloCrypt.open_world(ctx)
      end

    case found do
      {:ok, location, _label} ->
        location

      nil ->
        case Stuck.destination(Map.put(ctx, :bind, nil)) do
          {:ok, location, _kind, _label} -> Map.delete(location, :source)
          _ -> nil
        end
    end
  rescue
    error ->
      Logger.warning("[Death] Holo-Crypt lookup failed: #{Exception.message(error)}")
      nil
  end

  defp finish(state, guid, record, method, revive, fraction, details) do
    info = state.player_info[guid]
    state = revive.(state, guid, method, fraction)
    state = drop_record(state, guid)

    Logger.info(
      "[Death] #{character_name(info)} woke (#{method}) in world #{state.zone_id} after the #{record.place} dialog #{inspect(details)}",
      character_id: cid(info)
    )

    :telemetry.execute([:bezgelor, :death, :resurrected], %{count: 1}, Map.merge(%{method: method, world_id: state.zone_id, mode: Death.mode()}, details))

    state
  end

  defp refuse(state, guid, info, record, option, reason, cooldown_left) do
    Logger.warning("[Death] #{character_name(info)}: #{inspect(option)} refused (#{inspect(reason)})",
      character_id: cid(info)
    )

    :telemetry.execute([:bezgelor, :death, :refused], %{count: 1}, %{option: option, reason: reason})
    # The client closed its dialog when the button was pressed: open it again.
    send_show(state, guid, record, cooldown_left)
    if text = Death.refusal_text(reason), do: BezgelorWorld.Zone.CommandHooks.say(state, guid, text)
    state
  end

  # -- the auto-release timer ---------------------------------------------------------

  @doc "A `{:death, msg}` zone message (the auto-release timer)."
  @spec info(map(), term(), revive()) :: map()
  def info(state, {:force, guid, _token} = msg, revive) do
    if PendingSaves.saving?(state, guid),
      do: PendingSaves.hold(state, guid, &info(&1, msg, revive)),
      else: released(state, msg, revive)
  end

  def info(state, _msg, _revive), do: state

  defp released(state, {:force, guid, token}, revive) do
    with %{token: ^token} = record <- record(state, guid),
         %{ghost: %{}} = info <- state.player_info[guid] do
      if Death.group_fighting?(record, %{group_in_combat?: group_in_combat?(state, guid, info)}) do
        # The group still fights: the auto-release waits for the fight, and asks again.
        Process.send_after(self(), {:death, {:force, guid, token}}, @force_retry_ms)
        state
      else
        Logger.info("[Death] #{character_name(info)}: auto-release to a Holo-Crypt")
        :telemetry.execute([:bezgelor, :death, :auto_release], %{count: 1}, %{world_id: state.zone_id})
        holocrypt(state, guid, info, record, revive, :forced)
      end
    else
      _ -> state
    end
  end

  # -- another player's resurrection -------------------------------------------------------

  @doc """
  ClientResurrectRequest: player `guid` resurrects its target. `cast.(state,
  guid, request)` starts a cast (the zone's ordinary player cast).
  """
  @spec resurrect_other(map(), non_neg_integer(), (map(), non_neg_integer(), map() -> map())) :: map()
  def resurrect_other(state, guid, cast) do
    with %{ghost: nil, target: target} = info when is_integer(target) <- state.player_info[guid],
         %{ghost: %{}} <- state.player_info[target],
         %Entity{position: from} <- state.entities[guid],
         %Entity{position: to} <- state.entities[target],
         true <- Stuck.distance(from, to) <= @rez_reach || {:error, :too_far} do
      spell = Map.get(@rez_spells, Map.get(info.character, :class), @rez_spell_default)
      Logger.info("[Death] #{character_name(info)} resurrects player #{target} (spell #{spell})")
      cast.(state, guid, %{spell4_id: spell, target_id: target})
    else
      reason ->
        Logger.warning("[Death] player #{guid}: resurrect request refused (#{inspect(reason, limit: 3)})")
        state
    end
  end

  @doc """
  A Resurrect spell effect from `caster` landed on dead player `target`, to
  come back with `fraction` of its health (NexusForever
  `ResurrectionManager.ResurrectRequest`). The first request stands. A death
  that is a way out takes none: it would wake the player where it was caught.
  """
  @spec rez_request(map(), non_neg_integer(), non_neg_integer(), float(), non_neg_integer()) :: map()
  def rez_request(state, target, caster, fraction, spell_id \\ 0) do
    with %{ghost: %{}} = info <- state.player_info[target],
         %{caster_request: nil} = record <- record(state, target),
         false <- Map.get(record, :way_out, false) do
      options = Bitwise.bor(record.options, Death.flag(:caster))
      record = %{record | options: options, caster_request: %{caster: caster, fraction: fraction}}
      state = put_record(state, target, record)
      position = (state.entities[target] && state.entities[target].position) || {0.0, 0.0, 0.0}

      send_struct(info.connection, %ServerResurrectRequest{
        unit_id: caster,
        spell_id: spell_id,
        health_fraction: fraction,
        position: position
      })

      send_struct(info.connection, %ServerResurrectionUpdate{show_rez_flags: options, has_caster_rez_request: true})
      Logger.info("[Death] #{character_name(info)} may accept a resurrection from #{caster}")
      :telemetry.execute([:bezgelor, :death, :rez_offered], %{count: 1}, %{caster: caster, target: target})
      state
    else
      _ -> state
    end
  end

  # -- leaving ------------------------------------------------------------------------

  @doc "Player `guid` left the zone: forget its record (its timer finds nothing)."
  @spec left(map(), non_neg_integer()) :: map()
  def left(state, guid), do: drop_record(state, guid)

  # -- GM tools ----------------------------------------------------------------------------

  @doc """
  `/c death` and the portal: `:status` (the rules, the cooldown, the dialog),
  `:kill` (the player dies at once: to try the dialog), `:revive` (back at
  full health where it lies, no cost) and `:clear_cooldown` (Wake Here ready).
  Returns `{reply, state}`.
  """
  @spec admin(map(), non_neg_integer(), atom(), (map() -> map()), revive()) :: {term(), map()}
  def admin(state, guid, action, kill, revive) do
    case {action, state.player_info[guid]} do
      {_, nil} ->
        {{:error, :not_here}, state}

      {:status, info} ->
        {{:ok, status(state, guid, info)}, state}

      {:kill, %{ghost: nil}} ->
        Logger.info("[Death] GM: #{character_name(info_of(state, guid))} killed")
        {{:ok, :killed}, kill.(state)}

      {:kill, _} ->
        {{:error, :already_dead}, state}

      {:revive, %{ghost: %{}}} ->
        record = record(state, guid) || %{place: Death.place(state.zone_id)}
        {{:ok, :revived}, finish(state, guid, record, :gm, revive, 1.0, %{})}

      {:revive, _} ->
        {{:error, :not_dead}, state}

      {:clear_cooldown, info} ->
        persist_cooldown(info.character, nil)
        send(info.connection, {:run, self(), make_ref(), &session_cooldown(&1, nil)})
        {{:ok, :cleared}, update_character(state, guid, &Map.put(&1, :wake_here_ready_at, nil))}

      _ ->
        {{:error, :unknown_action}, state}
    end
  end

  defp status(state, guid, info) do
    values = Death.values()
    level = Map.get(info.character, :level, 1)

    %{
      mode: Death.mode(),
      dead?: info.ghost != nil,
      place: Death.place(state.zone_id),
      countdown_ms: values.countdown_ms,
      wake_here_cost: Death.wake_here_cost(level),
      wake_here_cooldown_left_ms: Death.cooldown_left_ms(Map.get(info.character, :wake_here_ready_at), DateTime.utc_now()),
      force_rez_ms: values.force_rez_ms,
      record: record(state, guid)
    }
  end

  defp info_of(state, guid), do: state.player_info[guid]

  @doc "The death record of a player (tests, portal), or nil."
  @spec record(map(), non_neg_integer()) :: map() | nil
  def record(state, guid), do: state |> Map.get(:death, %{}) |> Map.get(guid)

  # -- helpers ------------------------------------------------------------------------

  defp put_record(state, guid, record), do: Map.put(state, :death, Map.put(Map.get(state, :death, %{}), guid, record))
  defp drop_record(state, guid), do: Map.put(state, :death, Map.delete(Map.get(state, :death, %{}), guid))

  @doc """
  The player woke: ServerResurrectionShow with `dead` 0 (and no ghost). The client's
  handler (0x1403c1080) then hands movement back to the player's own unit
  (+0x6490 = +0x78), clears the target, and reports `bIsDead` false to the death
  window (`GameLib.GetPlayerDeathState`), which closes it also when the player did
  not press a button (auto-release, a GM revive). NexusForever sends the message only
  with `dead` 1.
  """
  @spec send_alive(map(), non_neg_integer()) :: :ok
  def send_alive(state, guid) do
    with %{connection: connection} <- state.player_info[guid] do
      send_struct(connection, %ServerResurrectionShow{ghost_id: 0, rez_cost: 0, dead: false, show_rez_flags: 0})
    end

    :ok
  end

  defp send_show(state, guid, record, cooldown_left) do
    now = now()

    with %{connection: connection} <- state.player_info[guid] do
      send_struct(connection, %ServerResurrectionShow{
        ghost_id: record.ghost_guid || 0,
        rez_cost: record.cost,
        time_until_rez_ms: max(record.countdown_until - now, 0),
        dead: true,
        show_rez_flags: record.options,
        has_caster_rez_request: record.caster_request != nil,
        time_until_wake_here_ms: cooldown_left,
        time_until_force_rez_ms: if(record.force_at, do: max(record.force_at - now, 0), else: 0)
      })
    end
  end

  defp send_struct(connection, %module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    Connection.send_packet(connection, module.opcode(), PacketWriter.to_binary(writer))
  end

  defp update_character(state, guid, fun) do
    case state.player_info[guid] do
      %{character: character} = info -> %{state | player_info: Map.put(state.player_info, guid, %{info | character: fun.(character)})}
      _ -> state
    end
  end

  defp credits(%{id: id}) when is_integer(id), do: safely(fn -> Wallet.credits(id) end) || 0
  defp credits(_), do: 0

  defp charge(_character, 0), do: {:ok, []}

  defp charge(%{id: id}, cost) when is_integer(id) do
    safely(fn -> Wallet.charge(id, cost) end) || {:error, :charge_failed}
  end

  defp charge(_, _), do: {:error, :no_character}

  defp spend_tokens(%{account_id: account_id}, cost) when is_integer(account_id) do
    case safely(fn ->
           Currencies.spend(account_id, Currencies.service_token(), cost, "wake_here")
         end) do
      {:ok, _balance, packets} -> {:ok, packets}
      {:error, reason} -> {:error, reason}
      _ -> {:error, :spend_failed}
    end
  end

  defp spend_tokens(_, _), do: {:error, :no_account}

  # Retail mode reads the account tier (Signature halves the cooldown); gentle does not.
  defp tier(character) do
    if Death.mode() == :retail and is_integer(Map.get(character, :account_id)),
      do: safely(fn -> BezgelorWorld.Account.Tier.of(character.account_id) end) || 0,
      else: 0
  end

  @doc false
  # Runs in the connection process (`{:run, ...}`): the session's character keeps the cooldown.
  def session_cooldown(%{session_data: %{character: %{} = character} = session} = state, ready_at),
    do: {:ok, [], %{state | session_data: %{session | character: Map.put(character, :wake_here_ready_at, ready_at)}}}

  def session_cooldown(state, _ready_at), do: {:ok, [], state}

  defp persist_cooldown(%{id: id}, ready_at) when is_integer(id) do
    Task.start(fn -> safely(fn -> BezgelorDb.CharacterServices.set_wake_here_ready_at(id, ready_at) end) end)
  end

  defp persist_cooldown(_, _), do: :ok

  defp safely(fun) do
    fun.()
  rescue
    error ->
      Logger.debug("[Death] #{Exception.message(error)}")
      nil
  catch
    :exit, reason ->
      Logger.debug("[Death] exit #{inspect(reason, limit: 3)}")
      nil
  end

  defp cid(%{character: character}), do: Map.get(character, :id)
  defp cid(_), do: nil

  defp character_name(%{character: %{name: name}}) when is_binary(name), do: name
  defp character_name(_), do: "player"

  defp now, do: System.monotonic_time(:millisecond)
end
