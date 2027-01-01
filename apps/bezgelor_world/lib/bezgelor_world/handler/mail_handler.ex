defmodule BezgelorWorld.Handler.MailHandler do
  @moduledoc """
  Mail messages (NexusForever `WorldServer/Network/Message/Handler/Mail/*`):
  parsed with `BezgelorProtocol.Packets.World.ClientMail` and run by
  `BezgelorWorld.Mail` on the connection, which replies with the packets the
  operation produced. Handlers aren't told their opcode, so each message has
  its own module (`MailHandler.Send`, ...), registered in
  `BezgelorWorld.HandlerRegistration`.

  The mailbox window is opened by the client itself on interaction; the server
  supplies the data (the inbox at login, pushed changes) and answers requests.
  A request that needs a mailbox (`MailboxUnitId`) is only honoured when that
  unit is a mailbox in this player's zone within GameFormula 237 `datafloat0`
  (20 m, the distance the client's own `MailSystemLib.AtMailbox` uses).
  """

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ClientMail
  alias BezgelorWorld.Handler.InventoryHandler
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance

  require Logger

  # EntityType.MailBox
  @mailbox_entity_type 12
  @default_range 20.0

  @doc false
  # Parse `payload` as `opcode`; run `fun.(ctx, message)` for a player in the world
  # and reply with the packets it returns.
  def dispatch(opcode, payload, state, fun) do
    session = state.session_data

    with {:ok, message} <- ClientMail.read(opcode, payload),
         %{id: cid, name: name} <- session[:character],
         true <- Map.get(session, :in_world, false) do
      Logger.metadata(character_id: cid, mail: opcode)
      Logger.debug("[Mail] #{opcode} from #{name}: #{inspect(message, limit: 20)}")
      packets = fun.(context(state, cid, name), message)
      after_mail(opcode, session)
      InventoryHandler.reply(packets, state)
    else
      {:error, reason} ->
        Logger.warning("[Mail] Could not parse #{opcode}: #{inspect(reason)}")
        {:ok, state}

      _ ->
        Logger.debug("[Mail] #{opcode} while not in the world")
        {:ok, state}
    end
  end

  @doc "The `BezgelorWorld.Mail` context of a connection."
  def context(state, character_id, name) do
    session = state.session_data

    %{
      character_id: character_id,
      character_name: name,
      level: Map.get(session[:character] || %{}, :level),
      at_mailbox?: &mailbox_in_range?(session, &1),
      near_mailbox?: fn -> any_mailbox_in_range?(session) end
    }
  end

  @doc """
  Is the player within reach of any mailbox in their zone? For a request that
  cannot name one: the client sends mail without attachments with mailbox unit 0.
  """
  @spec any_mailbox_in_range?(map()) :: boolean()
  def any_mailbox_in_range?(session) do
    with world_id when not is_nil(world_id) <- session[:world_id],
         %{position: player} when not is_nil(player) <- session[:entity] do
      {world_id, session[:instance_id] || 1}
      |> ZoneInstance.creatures_in_range(player, range())
      |> Enum.any?(
        &(&1.spawn_def[:entity_type] == @mailbox_entity_type and
            distance(player, &1.entity.position) < range())
      )
    else
      _ -> false
    end
  catch
    :exit, _ -> false
  end

  @doc """
  Is `unit_id` a mailbox in the player's zone within reach? The mailbox is
  looked up in the zone instance, the player's position is the session's.
  """
  @spec mailbox_in_range?(map(), non_neg_integer()) :: boolean()
  def mailbox_in_range?(session, unit_id) do
    with world_id when not is_nil(world_id) <- session[:world_id],
         %{position: player} when not is_nil(player) <- session[:entity],
         %{entity: %{position: mailbox}, spawn_def: spawn_def} <-
           ZoneInstance.get_unit({world_id, session[:instance_id] || 1}, unit_id),
         true <- spawn_def[:entity_type] == @mailbox_entity_type do
      distance(player, mailbox) < range()
    else
      _ -> false
    end
  catch
    :exit, _ -> false
  end

  defp range do
    case Store.get_game_formula(237) do
      {:ok, %{datafloat0: range}} when range > 0 -> range
      _ -> @default_range
    end
  end

  defp distance({ax, ay, az}, {bx, by, bz}) do
    :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))
  end

  # Taking an attachment fills the bags: CollectItem quest objectives count them.
  defp after_mail(opcode, session)
       when opcode in [:client_mail_take_attachment, :client_mail_take_all_from_selection] do
    with world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      ZoneInstance.items_changed({world_id, session[:instance_id] || 1}, guid, :all)
    end
  end

  defp after_mail(_opcode, _session), do: :ok

  defmodule Send do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.MailHandler
    alias BezgelorWorld.Mail

    @impl true
    def handle(payload, state),
      do: MailHandler.dispatch(:client_mail_send, payload, state, &Mail.send_mail/2)
  end

  defmodule Open do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.MailHandler
    alias BezgelorWorld.Mail

    @impl true
    def handle(payload, state),
      do:
        MailHandler.dispatch(:client_mail_open, payload, state, fn ctx, m ->
          Mail.mark_read(ctx, m.mail_ids)
        end)
  end

  defmodule Delete do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.MailHandler
    alias BezgelorWorld.Mail

    @impl true
    def handle(payload, state),
      do:
        MailHandler.dispatch(:client_mail_delete, payload, state, fn ctx, m ->
          Mail.delete_mail(ctx, m.mail_ids)
        end)
  end

  defmodule PayCod do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.MailHandler
    alias BezgelorWorld.Mail

    @impl true
    def handle(payload, state),
      do: MailHandler.dispatch(:client_mail_pay_cod, payload, state, &Mail.pay_cod/2)
  end

  defmodule Return do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.MailHandler
    alias BezgelorWorld.Mail

    @impl true
    def handle(payload, state),
      do: MailHandler.dispatch(:client_mail_return, payload, state, &Mail.return_mail/2)
  end

  defmodule TakeAttachment do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.MailHandler
    alias BezgelorWorld.Mail

    @impl true
    def handle(payload, state),
      do:
        MailHandler.dispatch(
          :client_mail_take_attachment,
          payload,
          state,
          &Mail.take_attachment/2
        )
  end

  defmodule TakeCash do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.MailHandler
    alias BezgelorWorld.Mail

    @impl true
    def handle(payload, state),
      do: MailHandler.dispatch(:client_mail_take_cash, payload, state, &Mail.take_cash/2)
  end

  defmodule TakeAll do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.MailHandler
    alias BezgelorWorld.Mail

    @impl true
    def handle(payload, state),
      do:
        MailHandler.dispatch(
          :client_mail_take_all_from_selection,
          payload,
          state,
          &Mail.take_all/2
        )
  end
end
