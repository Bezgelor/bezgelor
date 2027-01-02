defmodule BezgelorWorld.Guild.Operations do
  @moduledoc """
  `ClientGuildOperation` (and the two messages with its body, perk activation
  and bank tab rename) as calls into `BezgelorWorld.Guild.Core`: the one place
  that knows what each operation's `rank`, `data` and `text` mean (the layout
  taken from the client's own senders, see `ClientGuild`).

  Everything the core can't know is resolved here: the online player named by
  an invite (`Social.Presence`) and whether they ignore the inviter
  (`Social.Friends`). Operations that need the database (logs) or that touch
  the zone are handled by the manager.
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.Guild.{Core, Permissions, Result, Rules}
  alias BezgelorWorld.Social.{Friends, Presence}

  @doc """
  Run a decoded operation (`%{guild: {realm, id}, rank, data, text, operation}`)
  for `cid`. Returns `{state, effects}`; an operation nobody implements is
  answered with a debug log and nothing else.
  """
  @spec dispatch(Core.state(), integer(), map(), DateTime.t()) :: {Core.state(), Core.effects()}
  def dispatch(state, cid, %{guild: {_realm, gid}} = op, now) do
    run(state, cid, gid, op.operation, op, now)
  end

  defp run(state, cid, gid, :roster_request, _op, now) do
    case Core.guild(state, gid) do
      %{members: %{^cid => _}} = guild -> {state, [{:send, cid, Core.roster(state, guild, now)}]}
      _ -> {state, [{:send, cid, %BezgelorProtocol.Packets.World.Guild.Messages.Result{id: gid, result: Result.code(:not_in_that_guild)}}]}
    end
  end

  defp run(state, cid, gid, :member_invite, op, now) do
    target =
      case Presence.get_by_name(op.text) do
        nil -> nil
        r -> %{character_id: r.character_id, name: r.name, faction: r.faction}
      end

    ignored? = target != nil and Friends.ignores?(target.character_id, cid)
    Core.invite(state, cid, gid, target, ignored?, now)
  end

  defp run(state, cid, gid, :member_remove, op, now), do: Core.kick(state, cid, gid, op.text, now)
  defp run(state, cid, gid, :member_quit, _op, now), do: Core.quit(state, cid, gid, now)
  defp run(state, cid, gid, :member_promote, op, now), do: Core.promote(state, cid, gid, op.text, now)
  defp run(state, cid, gid, :member_demote, op, now), do: Core.demote(state, cid, gid, op.text, now)
  defp run(state, cid, gid, :make_leader, op, now), do: Core.make_leader(state, cid, gid, op.text, now)
  defp run(state, cid, gid, :nominate_or_vote, op, now), do: Core.nominate_or_vote(state, cid, gid, op.text, now)
  defp run(state, cid, gid, :disband, _op, now), do: Core.disband(state, cid, gid, now)
  defp run(state, cid, gid, :edit_player_note, op, now), do: Core.edit_note(state, cid, gid, op.text, now)

  defp run(state, cid, gid, :rank_add, op, _now),
    do: Core.rank_add(state, cid, gid, op.rank, op.text, op.data &&& 0xFFFFFFFF)

  defp run(state, cid, gid, :rank_delete, op, _now), do: Core.rank_delete(state, cid, gid, op.rank)
  defp run(state, cid, gid, :rank_rename, op, _now), do: Core.rank_rename(state, cid, gid, op.rank, op.text)

  defp run(state, cid, gid, :rank_permissions, op, _now),
    do: Core.rank_permissions(state, cid, gid, op.rank, op.data &&& 0xFFFFFFFF)

  defp run(state, cid, gid, :bank_tab_permissions, op, _now),
    do: Core.rank_bank_permissions(state, cid, gid, op.rank, op.data)

  defp run(state, cid, gid, :withdrawal_limit_change, op, _now),
    do: Core.rank_limit(state, cid, gid, op.rank, :money_limit, Permissions.limit_from_wire(op.data))

  defp run(state, cid, gid, :repair_limit_change, op, _now),
    do: Core.rank_limit(state, cid, gid, op.rank, :repair_limit, Permissions.limit_from_wire(op.data))

  defp run(state, cid, gid, :message_of_the_day, op, now), do: Core.motd(state, cid, gid, op.text, now)
  defp run(state, cid, gid, :additional_info, op, _now), do: Core.info(state, cid, gid, op.text)
  defp run(state, cid, gid, :tax_update, op, _now), do: Core.set_flags(state, cid, gid, op.data &&& 0xFFFFFFFF)
  defp run(state, cid, gid, :guild_rename, op, _now), do: Core.rename(state, cid, gid, op.text)
  defp run(state, cid, gid, :set_nameplate_affiliation, _op, _now), do: Core.set_affiliation(state, cid, gid)

  defp run(state, cid, gid, :bank_tab_rename, op, _now) do
    # The client sends the tab's InventoryLocation (100 + index).
    Core.rename_bank_tab(state, cid, gid, op.data - 100, op.text)
  end

  defp run(state, cid, gid, :purchase_perk, op, now) do
    if charged_for_nothing?(state, cid, gid, op.data, :purchase_perk),
      do: no_effect_yet(state, cid, gid, op.data, "bought"),
      else: Core.purchase_perk(state, cid, gid, op.data, completed_achievements(gid), now)
  end

  defp run(state, cid, gid, :activate_perk, op, now) do
    if charged_for_nothing?(state, cid, gid, op.data, :activate_perk),
      do: no_effect_yet(state, cid, gid, op.data, "activated"),
      else: Core.activate_perk(state, cid, gid, op.data, now)
  end

  defp run(state, cid, gid, :recruitment_description, op, _now),
    do: Core.recruitment(state, cid, gid, :description, op.text)

  defp run(state, cid, gid, :recruitment_min_level, op, _now),
    do: Core.recruitment(state, cid, gid, :min_level, op.data)

  defp run(state, cid, gid, :guild_classification, op, _now),
    do: Core.recruitment(state, cid, gid, :classification, op.data)

  # rank = demand level, data low = class, data high = role (0 assault, 1 support)
  defp run(state, cid, gid, :recruitment_demand, op, _now) do
    Core.recruitment(state, cid, gid, :demand, {op.data &&& 0xFFFFFFFF, op.data >>> 32 &&& 1, op.rank})
  end

  defp run(state, cid, gid, :set_my_recruitment_availability, op, _now),
    do: Core.availability(state, cid, gid, op.data)

  defp run(state, _cid, gid, operation, _op, _now) do
    {state, [{:log, :debug, "[Guild] operation #{inspect(operation)} on guild #{gid} is not handled here"}]}
  end

  # A member who may spend the guild's influence asks for a perk that does nothing yet (`Rules.perk_works?/1`). Every other
  # request is the core's to answer: from someone who may not, for an unknown perk, to buy one again, to activate one the
  # guild does not have.
  defp charged_for_nothing?(state, cid, gid, perk_id, operation) do
    with %{type: 1, perks: perks} = guild <- Core.guild(state, gid),
         true <- Core.can?(guild, cid, :spend_influence),
         {:ok, perk} <- Store.get_guild_perk(perk_id) do
      asked? =
        case operation do
          :purchase_perk ->
            not Map.has_key?(perks, perk_id)

          :activate_perk ->
            Map.has_key?(perks, perk_id) and Map.get(perk, :activateInfluenceCost, 0) > 0
        end

      asked? and not Rules.perk_works?(perk_id)
    else
      _ -> false
    end
  end

  defp no_effect_yet(state, cid, gid, perk_id, what) do
    {state,
     [
       {:system_message, cid,
        "This guild perk doesn't work yet, so it can't be #{what}. No influence was spent."},
       {:log, :info, "[Guild] perk #{perk_id} not #{what} for guild #{gid}: it has no effect yet"}
     ]}
  end

  # The guild's completed achievement ids (perks that need one).
  defp completed_achievements(gid) do
    BezgelorDb.Guilds.achievements(gid)
    |> Enum.filter(& &1.completed_at)
    |> Enum.map(& &1.achievement_id)
  rescue
    _ -> []
  end
end
