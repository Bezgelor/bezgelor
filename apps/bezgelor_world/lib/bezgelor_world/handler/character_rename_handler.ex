defmodule BezgelorWorld.Handler.CharacterRenameHandler do
  @moduledoc """
  ClientCharacterRename (0x0786): the character screen's Rename Character (the Account Services
  window, `CharacterScreenLib.RenameCharacter`). NexusForever has the two messages and no handler.

  The screen waits for ServerCharacterRenameResult: every request from the character screen gets
  one. A rename costs one Character Rename Token (account currency 3, `AccountCurrencyType.tbl`;
  the store's token, AccountItem 31, grants one). The token and the name change in one
  transaction, so a refused rename costs nothing.

  ## Checks, in order

  | Refused when | Result |
  |---|---|
  | the character is not the account's, or is deleted | RenameFailed |
  | the character is loading or in the world | RenameFailed_CharacterOnline |
  | the name is not one character creation accepts | RenameFailed_InvalidName |
  | another character has the name, or it is the name the character has | RenameFailed_UniqueName |
  | the account has no token | RenameFailed_NoCurrency |

  On success the account's currencies are sent first (ServerAccountCurrencySet, as on the character
  list) and then the result: the Account Services window counts the tokens again on the result's
  event. A request from a session that is in the world is not answered: the result is a message of
  the character screen.
  """

  @behaviour BezgelorProtocol.Handler

  alias BezgelorDb.Characters
  alias BezgelorProtocol.Handler.CharacterCreateHandler

  alias BezgelorProtocol.Packets.World.{
    ClientCharacterRename,
    ServerAccountCurrencySet,
    ServerCharacterRenameResult
  }

  alias BezgelorProtocol.{Connection, PacketReader, PacketWriter}
  alias BezgelorWorld.Account.Currencies
  alias BezgelorWorld.WorldManager

  require Logger

  # AccountCurrencyType.tbl 3 (NexusForever `CharacterRename`, the client's `NameChange`).
  @rename_token 3

  # The largest id a character row can have (bigint); the message carries 64 bits.
  @max_id 0x7FFF_FFFF_FFFF_FFFF

  @impl true
  def handle(payload, state) do
    case ClientCharacterRename.read(PacketReader.new(payload)) do
      {:ok, packet, _reader} ->
        request(packet, state)

      {:error, reason} ->
        Logger.warning("Failed to parse ClientCharacterRename: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp request(packet, state) do
    session = state.session_data
    account_id = session[:account_id]

    cond do
      is_nil(account_id) ->
        Logger.warning("Character rename attempted without authenticated account")
        {:error, :not_authenticated}

      Map.get(session, :in_world, false) ->
        Logger.warning(
          "Character rename of #{packet.character_id} asked from inside the world by account #{account_id}: ignored"
        )

        {:ok, state}

      true ->
        # Selection sends the name before the zone registers the chat session.
        # Keep selection from reading the old name between the check and debit.
        result = Connection.with_world_lock(session, fn -> rename(account_id, packet) end)
        answer(result, account_id, packet, state)
    end
  end

  defp rename(_account_id, %ClientCharacterRename{character_id: character_id})
       when character_id > @max_id,
       do: {:error, :not_found}

  defp rename(account_id, %ClientCharacterRename{character_id: character_id, name: name}) do
    with %{} = character <-
           Characters.get_character(account_id, character_id) || {:error, :not_found},
         :ok <-
           if(WorldManager.character_in_use?(account_id, character_id),
             do: {:error, :character_online},
             else: :ok
           ),
         :ok <-
           if(CharacterCreateHandler.valid_name?(name), do: :ok, else: {:error, :invalid_name}),
         # Before anything is taken, so that the refusal says why.
         {:ok, _character} <- Characters.rename_check(account_id, character_id, name),
         {:ok, _balance, _packets} <- pay_and_rename(account_id, character, name) do
      {:ok, character.name}
    end
  end

  defp pay_and_rename(account_id, character, name) do
    Currencies.spend(account_id, @rename_token, 1, "character_rename",
      details: %{character_id: character.id, from: character.name, to: name},
      write: fn ->
        case Characters.rename_character(account_id, character.id, name) do
          {:ok, _renamed} -> :ok
          {:error, reason} -> {:error, reason}
        end
      end
    )
  end

  defp answer({:ok, old_name}, account_id, packet, state) do
    Logger.info(
      "Renamed character '#{old_name}' (ID: #{packet.character_id}) to '#{packet.name}' for account #{account_id}"
    )

    Bezgelor.Events.emit(:character_renamed, %{
      character_id: packet.character_id,
      account_id: account_id,
      from: old_name,
      to: packet.name,
      by: :player
    })

    result = %ServerCharacterRenameResult{
      result: :ok,
      character_id: packet.character_id,
      name: packet.name
    }

    {:reply_multi_world_encrypted,
     [
       {:server_account_currency_set,
        encode(ServerAccountCurrencySet, Currencies.snapshot(account_id))},
       {:server_character_rename_result, encode(ServerCharacterRenameResult, result)}
     ], state}
  end

  defp answer({:error, reason}, account_id, packet, state) do
    result = refusal(reason)

    Logger.info(
      "Character #{packet.character_id} of account #{account_id} not renamed to " <>
        "#{inspect(String.slice(packet.name, 0, 32))}: #{inspect(reason)}"
    )

    # The name the character keeps (empty when it is not the account's to name).
    name =
      case packet.character_id <= @max_id &&
             Characters.get_character(account_id, packet.character_id) do
        %{name: name} -> name
        _ -> ""
      end

    packet = %ServerCharacterRenameResult{
      result: result,
      character_id: packet.character_id,
      name: name
    }

    {:reply_multi_world_encrypted,
     [{:server_character_rename_result, encode(ServerCharacterRenameResult, packet)}], state}
  end

  defp refusal(:not_found), do: :failed
  defp refusal(:character_online), do: :character_online
  defp refusal(:invalid_name), do: :invalid_name
  defp refusal(:name_taken), do: :name_taken
  defp refusal(:insufficient_funds), do: :no_currency

  # The name went to someone else, or the character was deleted, between the check and the payment.
  defp refusal(:write_failed), do: :failed
  defp refusal(_other), do: :internal

  defp encode(module, packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end
end
