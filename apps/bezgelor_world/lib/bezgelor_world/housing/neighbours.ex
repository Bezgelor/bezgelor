defmodule BezgelorWorld.Housing.Neighbours do
  @moduledoc """
  Neighbours and roommates (designed: NexusForever has the messages, two
  empty handlers and no storage; the rules come from the client's senders and
  handlers, docs/research/2026-10-11-housing.md).

  - **Invite** (0x0512, `HousingLib.NeighborInviteByName`, `/neighbor`, the
    friend list): a target named, or the target's character identity with no
    name. The inviter and the target must both own a residence (the client's
    Neighbour_PlayerNotAHomeowner), be of the same faction, be online, not
    ignore each other (Neighbour_PlayerIsIgnored, Neighbour_IgnoredByPlayer),
    not already neighbours, and neither list full (the client has a line for each:
    "$1p neighbor list is full.", "Your neighbor list is full."). The target gets
    ServerHousingNeighbourInviteReceived; the invite waits
    `invite_timeout_ms/0` (`BezgelorWorld.Housing.Invites`, one per target).
  - **Answer** (0x0513, one bit, no identity: the server remembers the invite).
    Accepting makes the two residences neighbours of each other (designed:
    mutual; both lists are looked at again) and both players get ServerHousingResult 16 (RequestAccepted, which
    fires HousingNeighborInviteAccepted with the other's name) and a
    ServerHousingNeighbourUpdate Add. Declining: both get 13
    (HousingNeighborInviteDeclined); a timeout: the inviter gets 12.
  - **Evict** (0x0515): the neighbour's character identity (or a name); the
    link is removed both ways, both lists get an Update Remove.
  - **Permission** (0x0518): 0 neighbour, 1 roommate (may decorate the
    residence), 2 account (the owner's other characters only).

  The client names neighbours itself with ClientPlayerInfoRequest (type 4)
  from their identities. Each change reaches the residence's running zone
  (`:neighbours_changed`), which updates who may decorate and sends out
  visitors who may no longer stay.
  """

  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Packets.World.Housing, as: P
  alias BezgelorWorld.Housing
  alias BezgelorWorld.Housing.{Invites, Rules}
  alias BezgelorWorld.Social.Friends

  require Logger

  # ServerHousingResult codes (NexusForever HousingResult).
  @player_not_found 3
  @not_online 4
  @not_homeowner 5
  @doesnt_exist 6
  @invalid_neighbour 7
  @already 8
  @no_pending 9
  @wrong_faction 10
  @full 11
  @declined 13
  @invalid_permissions 14
  @accepted 16
  @invite_pending 19
  @target_ignored 43
  @ignored_by_target 44

  # NeighbourResult (ServerHousingNeighbourUpdate).
  @update_add 0
  @update_permissions 1
  @update_remove 2

  @doc "How many neighbours a residence may have (designed: 50)."
  def limit, do: Application.get_env(:bezgelor_world, :housing_neighbour_limit, 50)

  @doc "How long an invite waits for an answer (designed: 60 s)."
  def invite_timeout_ms,
    do: Application.get_env(:bezgelor_world, :housing_invite_timeout_ms, 60_000)

  @doc "ServerHousingNeighbours for a character's residence (empty without one)."
  @spec list_packet(integer()) :: struct()
  def list_packet(character_id) do
    neighbours =
      case Housing.residence_of(character_id) do
        %{id: rid} -> safe(fn -> Db.neighbours(rid) end) || []
        _ -> []
      end

    %P.ServerHousingNeighbours{neighbours: Enum.map(neighbours, &entry/1)}
  end

  @doc "A Neighbour entry: the character id, its identity and permission."
  def entry(%{character_id: cid, permission: permission}),
    do: %{character_id: cid, identity: {P.realm_id(), cid}, permissions: permission}

  # -- invite --------------------------------------------------------------------------

  @doc """
  ClientHousingNeighbourInvite from the session's character: `target` is a
  name, or a character identity `{realm, id}`. Returns the packets for the
  inviter.
  """
  @spec invite(map(), String.t() | nil, {integer(), integer()} | nil) :: list()
  def invite(session, name, identity) do
    inviter = session[:character]

    with {:ok, own} <- own_residence(inviter),
         {:ok, target} <- find_character(name, identity),
         :ok <- check_invite(inviter, own, target) do
      case Invites.put(target.id, %{
             inviter_id: inviter.id,
             inviter_name: inviter.name,
             residence_id: own.id
           }) do
        :ok ->
          send_to(target.id, [
            %P.ServerHousingNeighbourInviteReceived{
              residence_id: own.id,
              inviter_name: inviter.name
            }
          ])

          Logger.info("[Housing] #{inviter.name} invited #{target.name} to be neighbours")
          []

        {:error, :pending} ->
          refuse(
            inviter,
            own_id(own),
            target.name,
            @invite_pending,
            "invite to #{target.name}: one is pending"
          )
      end
    else
      {:error, code, target_name} ->
        refuse(inviter, 0, target_name, code, "invite #{inspect(name || identity)}")
    end
  end

  defp own_id({:ok, r}), do: r.id
  defp own_id(%{id: id}), do: id

  defp own_residence(character) do
    case Housing.residence_of(character.id) do
      nil -> {:error, @not_homeowner, character.name}
      r -> {:ok, r}
    end
  end

  defp find_character(name, _identity) when is_binary(name) and name != "" do
    case safe(fn -> BezgelorDb.Characters.get_character_by_name(name) end) do
      nil -> {:error, @doesnt_exist, name}
      c -> {:ok, c}
    end
  end

  defp find_character(_name, {_realm, id}) when is_integer(id) and id > 0 do
    case safe(fn -> BezgelorDb.Characters.get_character(id) end) do
      %{deleted_at: nil} = c -> {:ok, c}
      _ -> {:error, @player_not_found, ""}
    end
  end

  defp find_character(_, _), do: {:error, @player_not_found, ""}

  defp check_invite(inviter, own, target) do
    target_residence = Housing.residence_of(target.id)

    cond do
      target.id == inviter.id -> {:error, @invalid_neighbour, target.name}
      not BezgelorWorld.Services.online?(target.id) -> {:error, @not_online, target.name}
      ignores?(inviter.id, target.id) -> {:error, @target_ignored, target.name}
      ignores?(target.id, inviter.id) -> {:error, @ignored_by_target, target.name}
      target_residence == nil -> {:error, @not_homeowner, target.name}
      target.faction_id != inviter.faction_id -> {:error, @wrong_faction, target.name}
      safe(fn -> Db.neighbour(own.id, target.id) end) != nil -> {:error, @already, target.name}
      full?(own.id) -> {:error, @full, inviter.name}
      full?(target_residence.id) -> {:error, @full, target.name}
      true -> :ok
    end
  end

  # Has this residence as many neighbours as it may have?
  defp full?(residence_id), do: (safe(fn -> Db.neighbour_count(residence_id) end) || 0) >= limit()

  defp ignores?(owner, other), do: safe(fn -> Friends.on_ignore_list?(owner, other) end) == true

  @doc "ClientHousingNeighbourInviteResponse from the session's character."
  @spec respond(map(), boolean()) :: list()
  def respond(session, accept) do
    me = session[:character]

    case Invites.take(me.id) do
      nil ->
        refuse(me, 0, "", @no_pending, "answer without an invite")

      invite when accept ->
        accept(me, invite)

      invite ->
        Logger.info("[Housing] #{me.name} declined #{invite.inviter_name}'s neighbour invite")

        send_to(invite.inviter_id, [
          Housing.result_packet(invite.residence_id, me.name, @declined)
        ])

        [Housing.result_packet(invite.residence_id, invite.inviter_name, @declined)]
    end
  end

  defp accept(me, invite) do
    with %{id: my_rid} <- Housing.residence_of(me.id),
         {:mine, false} <- {:mine, full?(my_rid)},
         {:theirs, false} <- {:theirs, full?(invite.residence_id)},
         :ok <-
           safe(fn -> Db.link(invite.residence_id, invite.inviter_id, my_rid, me.id) end) ||
             :error do
      Logger.info("[Housing] #{me.name} and #{invite.inviter_name} are now neighbours")

      Bezgelor.Events.emit(:housing_neighbour_added, %{
        character_id: me.id,
        residence_id: my_rid,
        neighbour_character_id: invite.inviter_id,
        participant_character_ids: [invite.inviter_id]
      })

      changed([invite.residence_id, my_rid])

      send_to(invite.inviter_id, [
        Housing.result_packet(invite.residence_id, me.name, @accepted),
        %P.ServerHousingNeighbourUpdate{
          neighbour: entry(%{character_id: me.id, permission: 0}),
          result: @update_add
        }
      ])

      [
        Housing.result_packet(my_rid, invite.inviter_name, @accepted),
        %P.ServerHousingNeighbourUpdate{
          neighbour: entry(%{character_id: invite.inviter_id, permission: 0}),
          result: @update_add
        }
      ]
    else
      # (filled up since the invite) Whose list is full, to both.
      {whose, true} ->
        name = if whose == :mine, do: me.name, else: invite.inviter_name
        send_to(invite.inviter_id, [Housing.result_packet(invite.residence_id, name, @full)])
        refuse(me, invite.residence_id, name, @full, "accept: the list of #{name} is full")

      _ ->
        refuse(
          me,
          invite.residence_id,
          invite.inviter_name,
          @not_homeowner,
          "accept without a residence"
        )
    end
  end

  @doc "An invite ran out (`Invites`): the inviter is told (Neighbour_RequestTimedOut, 12)."
  @spec timed_out(integer(), map()) :: :ok
  def timed_out(target_id, invite) do
    name =
      case safe(fn -> BezgelorDb.Characters.get_character(target_id) end) do
        %{name: n} -> n
        _ -> ""
      end

    Logger.info("[Housing] #{invite.inviter_name}'s neighbour invite to #{name} timed out")
    send_to(invite.inviter_id, [Housing.result_packet(invite.residence_id, name, 12)])
  end

  # -- evict, permissions --------------------------------------------------------------

  @doc "ClientHousingNeighbourEvict: remove a neighbour (both ways)."
  @spec evict(map(), String.t() | nil, {integer(), integer()} | nil) :: list()
  def evict(session, name, identity) do
    me = session[:character]

    with {:ok, own} <- own_residence(me),
         {:ok, target} <- find_character(name, identity),
         %{} <-
           safe(fn -> Db.neighbour(own.id, target.id) end) ||
             {:error, @invalid_neighbour, target.name} do
      their = Housing.residence_of(target.id)
      Db.unlink(own.id, me.id, their && their.id, target.id)
      Logger.info("[Housing] #{me.name} evicted neighbour #{target.name}")

      Bezgelor.Events.emit(:housing_neighbour_removed, %{
        character_id: me.id,
        residence_id: own.id,
        neighbour_character_id: target.id,
        participant_character_ids: [target.id]
      })

      changed(Enum.reject([own.id, their && their.id], &is_nil/1))

      send_to(target.id, [
        %P.ServerHousingNeighbourUpdate{
          neighbour: entry(%{character_id: me.id, permission: 0}),
          result: @update_remove
        }
      ])

      [
        %P.ServerHousingNeighbourUpdate{
          neighbour: entry(%{character_id: target.id, permission: 0}),
          result: @update_remove
        }
      ]
    else
      {:error, code, target_name} ->
        refuse(me, 0, target_name, code, "evict #{inspect(name || identity)}")
    end
  end

  @doc "ClientHousingNeighbourSetPermission: 0 neighbour, 1 roommate, 2 account."
  @spec set_permission(map(), String.t() | nil, {integer(), integer()} | nil, non_neg_integer()) ::
          list()
  def set_permission(session, name, identity, permission) do
    me = session[:character]

    with {:ok, own} <- own_residence(me),
         {:ok, target} <- find_character(name, identity),
         true <- permission in 0..2 || {:error, @invalid_permissions, target.name},
         true <-
           (permission != 2 or target.account_id == me.account_id) ||
             {:error, @invalid_permissions, target.name},
         %{} <-
           safe(fn -> Db.neighbour(own.id, target.id) end) ||
             {:error, @invalid_neighbour, target.name},
         :ok <- Db.put_neighbour(own.id, target.id, permission) do
      Logger.info(
        "[Housing] #{me.name} set #{target.name}'s permission on residence #{own.id} to #{permission}"
      )

      Bezgelor.Events.emit(:housing_permission_changed, %{
        character_id: me.id,
        residence_id: own.id,
        permission: permission,
        neighbour_character_id: target.id,
        participant_character_ids: [target.id]
      })

      changed([own.id])

      [
        %P.ServerHousingNeighbourUpdate{
          neighbour: entry(%{character_id: target.id, permission: permission}),
          result: @update_permissions
        }
      ]
    else
      {:error, code, target_name} ->
        refuse(
          me,
          0,
          target_name,
          code,
          "permission #{permission} for #{inspect(name || identity)}"
        )

      _ ->
        refuse(me, 0, name || "", 1, "permission #{permission}")
    end
  end

  @doc "May the character with `relation` be given `permission`? (`Rules`)"
  def roommate?(permission), do: permission == Rules.roommate()

  # -- plumbing -------------------------------------------------------------------------

  # The residences' running zones learn their neighbours changed.
  defp changed(residence_ids) do
    for rid <- residence_ids, do: Housing.call_zone(rid, :neighbours_changed)
    :ok
  end

  defp refuse(character, residence_id, name, code, what) do
    Logger.warning("[Housing] #{character.name} neighbour #{what} refused (result #{code})")
    Bezgelor.Events.emit(:housing_refused, %{character_id: character.id, result: code})
    [Housing.result_packet(residence_id, name, code)]
  end

  defp send_to(character_id, packets) do
    case BezgelorWorld.WorldManager.get_session_by_character(character_id) do
      %{connection_pid: pid} when is_pid(pid) ->
        for p <- packets,
            {opcode, payload} = Housing.encode(p),
            do: Connection.send_packet(pid, opcode, payload)

        :ok

      _ ->
        :ok
    end
  end

  defp safe(fun) do
    fun.()
  rescue
    error ->
      Logger.warning("[Housing] #{Exception.message(error)}")
      nil
  catch
    :exit, _ -> nil
  end
end
