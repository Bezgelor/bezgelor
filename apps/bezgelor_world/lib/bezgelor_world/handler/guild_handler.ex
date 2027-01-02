defmodule BezgelorWorld.Handler.GuildHandler.Macros do
  @moduledoc false

  # `message Name, :opcode`: a handler module for one client message (handlers
  # aren't told their opcode, so each message is a module of its own).
  defmacro message(name, opcode) do
    quote do
      defmodule unquote(name) do
        @moduledoc false
        @behaviour BezgelorProtocol.Handler

        @impl true
        def handle(payload, state),
          do: BezgelorWorld.Handler.GuildHandler.handle(unquote(opcode), payload, state)
      end
    end
  end
end

defmodule BezgelorWorld.Handler.GuildHandler do
  @moduledoc """
  The client's guild messages (NexusForever `Handler/Guild`, and the ones it
  never handled): operations, registration, invitations, the holomark, the bank
  and recruitment. Each is parsed by `Packets.World.ClientGuild`, checked for a
  player who is in the world, and handed to `BezgelorWorld.Guild.Manager`
  (the rules and state) or `BezgelorWorld.Guild.Bank` (the bank's database
  transactions, run here in the player's connection process like mail). Where a
  player wears the holomark is the character's own setting: it goes into the
  character's flags and to the zone.

  ## Registering

  The client's own checks come first; the server repeats them: the level
  (`GuildLib.GetMinimumLevel`: 12 for a guild, 50 for a war party), a guild
  registrar within reach for a guild (the unit id in the message) and the
  credits (GameFormula 764, taken in the transaction that creates the guild).
  """

  import BezgelorWorld.Handler.GuildHandler.Macros

  alias BezgelorProtocol.Holomark
  alias BezgelorProtocol.Packets.World.{ClientGuild, ServerCharacterFlagsUpdated}
  alias BezgelorProtocol.Packets.World.Guild.Messages, as: P
  alias BezgelorWorld.Guild.{Bank, Manager, Result, Types}
  alias BezgelorWorld.{Interaction, Social}
  alias BezgelorWorld.Social.Presence
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance

  require Logger

  message Operation, :client_guild_operation
  message PerkActivate, :client_guild_perk_activate
  message BankTabRename, :client_guild_bank_tab_rename
  message Register, :client_guild_register
  message InviteResponse, :client_guild_invite_response
  message HolomarkUpdate, :client_guild_holomark_update
  message StandardModify, :client_guild_standard_modify
  message SetStandard, :client_guild_set_standard
  message BankTabOpen, :client_guild_bank_tab_open
  message BankTransaction, :client_guild_bank_transaction
  message BankTransaction2, :client_guild_bank_transaction2
  message BankMoney, :client_guild_bank_money_transaction
  message RecruitmentSubscribe, :client_recruitment_guild_subscribe
  message BossTokens, :client_war_party_boss_tokens_request

  @tab_base 100
  # Creature2.activationFlags
  @registrar_flag 0x100
  @community_registrar_flag 0x4000000
  @bank_flag 0x8000

  @doc false
  def handle(opcode, payload, state) do
    with {:ok, message} <- ClientGuild.read(opcode, payload),
         %{id: cid} = character when is_integer(cid) <- state.session_data[:character],
         true <- state.session_data[:entity_guid] != nil do
      Logger.metadata(character_id: cid, character: character.name)
      Logger.debug("[Guild] #{opcode} from #{character.name}: #{inspect(message, limit: 10)}")
      run(opcode, message, character, state)
    else
      {:error, reason} ->
        Logger.warning("[Guild] could not read #{opcode}: #{inspect(reason)}")
        {:ok, state}

      _ ->
        Logger.debug("[Guild] #{opcode} while not in the world")
        {:ok, state}
    end
  end

  defp reply(packets, state), do: {:reply_multi_world_encrypted, Enum.map(packets, &encode/1), state}

  defp encode(%module{} = packet), do: {module.opcode(), Social.encode(packet)}

  ## Operations

  defp run(op, m, character, state)
       when op in [:client_guild_operation, :client_guild_perk_activate, :client_guild_bank_tab_rename] do
    Manager.operation(character.id, m)
    {:ok, state}
  end

  ## Registering

  defp run(:client_guild_register, m, character, state) do
    cid = character.id

    case register_checks(m, character, state) do
      {:ok, fee} ->
        Manager.register(cid, %{
          type: m.type,
          name: m.name,
          master_title: m.master_title,
          council_title: m.council_title,
          member_title: m.member_title,
          standard: m.standard,
          alternate_cost: m.alternate_cost,
          fee: fee
        })

        {:ok, state}

      {:error, result} ->
        Logger.warning("[Guild] #{character.name} can't register #{inspect(m.name)}: #{result}")
        reply([%P.Result{id: 0, target_name: m.name, result: Result.code(result)}], state)
    end
  end

  defp run(:client_guild_invite_response, m, character, state) do
    Manager.invite_response(character.id, m.accepted)
    {:ok, state}
  end

  defp run(:client_guild_holomark_update, m, character, state) do
    mask = Holomark.flag_mask()
    flags = Holomark.flags(m)

    case BezgelorDb.Characters.set_flags(character.id, mask, flags) do
      {:ok, all} ->
        zone = {state.session_data[:world_id], state.session_data[:instance_id] || 1}
        ZoneInstance.set_holomark(zone, state.session_data[:entity_guid], flags)

        # A teleport sends the session's character again.
        state = put_in(state.session_data[:character], Map.put(character, :flags, all))
        reply([%ServerCharacterFlagsUpdated{flags: all}], state)

      {:error, reason} ->
        Logger.warning(
          "[Guild] #{character.name}'s holomark choice was not saved: #{inspect(reason)}"
        )

        {:ok, state}
    end
  end

  defp run(op, m, character, state) when op in [:client_guild_standard_modify, :client_guild_set_standard] do
    {_realm, gid} = m.guild
    Manager.set_standard(character.id, gid, m.standard)
    {:ok, state}
  end

  defp run(:client_recruitment_guild_subscribe, m, character, state) do
    Manager.recruitment_subscribe(character.id, m.subscribe)
    {:ok, state}
  end

  defp run(:client_war_party_boss_tokens_request, m, _character, state) do
    {_realm, gid} = m.guild
    reply([%P.WarPartyBossTokens{id: gid, tokens: []}], state)
  end

  ## Bank

  defp run(:client_guild_bank_tab_open, m, character, state) do
    {_realm, gid} = m.guild

    with :ok <- banker(state) do
      reply(Bank.open_tab(ctx(character), gid, m.tab), state)
    else
      {:error, result} -> reply([%P.Result{id: gid, result: Result.code(result)}], state)
    end
  end

  defp run(:client_guild_bank_transaction2, m, character, state) do
    {_realm, gid} = m.guild

    with :ok <- banker(state) do
      packets =
        case {bank_tab(m.dest), bank_tab(m.source)} do
          # inventory -> bank: a deposit
          {{:bank, tab, slot}, _} ->
            Bank.deposit(ctx(character), gid, %{
              tab: tab,
              slot: if(m.first_free_slot, do: nil, else: slot),
              inventory_guid: m.inventory_guid,
              count: m.count
            })

          # bank -> inventory: a withdrawal
          {_, {:bank, tab, slot}} ->
            Bank.withdraw(ctx(character), gid, %{tab: tab, slot: slot, count: m.count})

          _ ->
            [%P.Result{id: gid, result: Result.code(:unable_to_process)}]
        end

      reply(packets, state)
    else
      {:error, result} -> reply([%P.Result{id: gid, result: Result.code(result)}], state)
    end
  end

  defp run(:client_guild_bank_transaction, m, character, state) do
    {_realm, gid} = m.guild

    with :ok <- banker(state),
         {:bank, from_tab, from_slot} <- bank_tab(m.location),
         {:bank, to_tab, to_slot} <- bank_tab(m.location2) do
      # Unlike the deposit and withdrawal message, the first location is the source.
      reply(
        Bank.move(ctx(character), gid, %{from: {from_tab, from_slot}, to: {to_tab, to_slot}, count: m.count}),
        state
      )
    else
      {:error, result} -> reply([%P.Result{id: gid, result: Result.code(result)}], state)
      _ -> reply([%P.Result{id: gid, result: Result.code(:not_a_bank_tab)}], state)
    end
  end

  defp run(:client_guild_bank_money_transaction, m, character, state) do
    {_realm, gid} = m.guild

    with :ok <- banker(state) do
      reply(Bank.money(ctx(character), gid, m.amount), state)
    else
      {:error, result} -> reply([%P.Result{id: gid, result: Result.code(result)}], state)
    end
  end

  defp ctx(character), do: %{character_id: character.id, character_name: character.name}

  # An ItemLocation inside a guild bank: {100 + tab, slot}.
  defp bank_tab({location, slot}) when location >= @tab_base and location < @tab_base + 10,
    do: {:bank, location - @tab_base, slot}

  defp bank_tab(_), do: :other

  ## Checks

  # The player must have a guild bank open and be within reach of it.
  defp banker(state) do
    case state.session_data[:guild_bank_unit] do
      unit when is_integer(unit) and unit != 0 ->
        if creature_flag?(state.session_data, unit, @bank_flag) and Interaction.near?(state.session_data, unit),
          do: :ok,
          else: {:error, :banker_out_of_range}

      _ ->
        {:error, :banker_out_of_range}
    end
  end

  defp register_checks(m, character, state) do
    level = (Presence.get(character.id) || %{}) |> Map.get(:level, character.level)

    cond do
      not Types.valid?(m.type) -> {:error, :unable_to_process}
      level < Types.min_level(m.type) -> {:error, :not_high_enough_level}
      not registrar?(m, state) -> {:error, :vendor_out_of_range}
      true -> charge(m, character)
    end
  end

  defp charge(m, _character) do
    cost = Types.create_cost(m.type, m.alternate_cost)

    cond do
      cost.service_tokens > 0 -> {:error, :not_enough_credits}
      true -> {:ok, cost.credits}
    end
  end

  # Guilds are registered at a Guild Registrar (Creature2 activationFlags 0x100), communities at a
  # Community Registrar (0x4000000); circles, war parties and arena teams from their own windows.
  defp registrar?(%{type: type, unit_id: unit}, state) when type in [1, 7] do
    flag = if type == 1, do: @registrar_flag, else: @community_registrar_flag

    unit != 0 and creature_flag?(state.session_data, unit, flag) and
      Interaction.near?(state.session_data, unit)
  end

  defp registrar?(_m, _state), do: true

  defp creature_flag?(session, unit, flag) do
    with {:ok, %{creature_id: creature_id}} <- Interaction.unit(session, unit),
         {:ok, %{activationFlags: flags}} <- BezgelorData.Store.get_creature_full(creature_id) do
      Bitwise.band(flags, flag) != 0
    else
      _ -> false
    end
  end
end
