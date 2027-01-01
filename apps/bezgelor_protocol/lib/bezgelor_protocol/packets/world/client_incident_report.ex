defmodule BezgelorProtocol.Packets.World.ClientIncidentReport do
  @moduledoc """
  ClientIncidentReport (0x06C5): the client's "Report Player" window (addon `ReportPlayer`,
  slash command /report, and the Report buttons on chat lines, mail, invites, trades and
  PvP matches). It is not the bug window (that is `ClientReportBug`). The window's Yes button is
  an ActionConfirmButton of type ReportPlayer carrying an `IncidentReport` object, which the
  client packs with `Msg_06c5_ClientIncidentReport_pack` (0x14009fd30, struct size 48).

  ## Layout (bit-packed, from the decompiled pack function)

  ```
  realm_id         : 14 bits   Identity of the reported character (Msg_01b6): realm
  character_id     : 64 bits                                         and character id
  reason           : 3 bits    IncidentReportLib.CodeEnumReportPlayerReason: Spam, Bot, Cheat, AFK
  source           : 4 bits    CodeEnumReportPlayerSource: Default, Mail, FriendRequest,
                               PartyRequest, InWorld, Chat, GuildRequest, PvpMatch, TradeRequest,
                               AccountFriendRequest, NeighborRequest, Overturn
  name             : wide string   Default: the name typed into the window. Every other source:
                               the text that is reported, if there is any (see below)
  context_id       : 64 bits   Mail: the mail's id. Chat and Default: 0
  extra_id         : 32 bits   a float: days from now to the moment the report is about, so
                               negative. Chat: when the line was shown. Else: when the window opened
  permanent_ignore : 1 bit     the "ignore this player" check box (SetPermanentIgnore); the client
                               leaves adding the ignore to the server (ReportPlayer.lua)
  ```

  The player-visible confirmation ("Your report has been received") is the client's own
  `GenericEvent_SystemChannelMessage`; no server message answers this one.

  The reason and source numbers are the client's own: the tables it registers
  `CodeEnumReportPlayerReason` and `CodeEnumReportPlayerSource` from (0x140c33860, 0x140c34b50), and
  each caller passes the number of its source.

  ## What a report carries

  The report object has a name (GetName), a text and a copy of the text, and the message sends the
  copy (0x14073e640). The two constructors are 0x14073de90 (a typed name, a chat line) and 0x14073e140
  (the others). For a typed name both are that name. For a chat line the text is the line, out of the
  client's ring of shown lines (filled at 0x140405ac0). For a mail it is a text the client writes from
  the subject and the message (0x1406b4850). A report from a unit, a guild, a neighbour invite or a PvP
  match has none. So the name of the reported player is not sent, except when it was typed: the
  identity says who it is.
  """

  @behaviour BezgelorProtocol.Packet.Readable

  alias BezgelorProtocol.PacketReader

  @reasons %{0 => :spam, 1 => :bot, 2 => :cheat, 3 => :afk}
  @sources %{
    0 => :default,
    1 => :mail,
    2 => :friend_request,
    3 => :party_request,
    4 => :in_world,
    5 => :chat,
    6 => :guild_request,
    7 => :pvp_match,
    8 => :trade_request,
    9 => :account_friend_request,
    10 => :neighbor_request,
    11 => :overturn
  }

  defstruct realm_id: 0,
            character_id: 0,
            reason: 0,
            source: 0,
            name: "",
            context_id: 0,
            extra_id: 0,
            permanent_ignore: false

  @type t :: %__MODULE__{}

  @impl true
  def opcode, do: :client_incident_report

  @doc "The reason as an atom (`:unknown` for a value outside the Lua enum)."
  @spec reason(t()) :: atom()
  def reason(%__MODULE__{reason: r}), do: Map.get(@reasons, r, :unknown)

  @doc "The source as an atom (`:unknown` for a value outside the Lua enum)."
  @spec source(t()) :: atom()
  def source(%__MODULE__{source: s}), do: Map.get(@sources, s, :unknown)

  @doc "The name typed into the window (the Default source), or nil: no other report sends one."
  @spec typed_name(t()) :: String.t() | nil
  def typed_name(%__MODULE__{source: 0, name: name}), do: filled(name)
  def typed_name(%__MODULE__{}), do: nil

  @doc "The reported text, a chat line or a mail, or nil."
  @spec text(t()) :: String.t() | nil
  def text(%__MODULE__{source: 0}), do: nil
  def text(%__MODULE__{name: text}), do: filled(text)

  defp filled(text) do
    case String.trim(text) do
      "" -> nil
      text -> text
    end
  end

  @doc "The id of the reported mail, or nil."
  @spec mail_id(t()) :: pos_integer() | nil
  def mail_id(%__MODULE__{source: 1, context_id: id}) when id > 0, do: id
  def mail_id(%__MODULE__{}), do: nil

  @doc "`extra_id` read as the float it is: days from now, negative for the past. Nil for no number."
  @spec days_from_now(t()) :: float() | nil
  def days_from_now(%__MODULE__{extra_id: bits}) do
    case <<bits::32>> do
      <<days::float-32>> -> days
      _ -> nil
    end
  end

  @impl true
  @spec read(PacketReader.t()) :: {:ok, t(), PacketReader.t()} | {:error, term()}
  def read(reader) do
    with {:ok, realm_id, reader} <- PacketReader.read_bits(reader, 14),
         {:ok, character_id, reader} <- PacketReader.read_bits(reader, 64),
         {:ok, reason, reader} <- PacketReader.read_bits(reader, 3),
         {:ok, source, reader} <- PacketReader.read_bits(reader, 4),
         {:ok, name, reader} <- PacketReader.read_wide_string(reader),
         {:ok, context_id, reader} <- PacketReader.read_bits(reader, 64),
         {:ok, extra_id, reader} <- PacketReader.read_bits(reader, 32),
         {:ok, ignore, reader} <- PacketReader.read_bit(reader) do
      {:ok,
       %__MODULE__{
         realm_id: realm_id,
         character_id: character_id,
         reason: reason,
         source: source,
         name: name,
         context_id: context_id,
         extra_id: extra_id,
         permanent_ignore: ignore == 1
       }, reader}
    end
  end
end
