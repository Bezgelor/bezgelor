defmodule BezgelorProtocol.Packets.World.ServerForceKick do
  @moduledoc """
  ServerForceKick (0x036A): the server is ending the connection, and why.

  `reason` 5 bits (WildStar64 unpack 0x14007e950, struct 4 bytes). The client turns the reason
  into the text it shows with 0x1400168a0, a jump table over reasons 6 to 20; the texts are the
  client's own (its localized text ids in parentheses):

  | Reason | Text |
  |---|---|
  | 6 | You were logged out by a GM. (584168) |
  | 7 | You lost connection with the server due to inactivity. (680846) |
  | 8 | Lost connection with user server. (584165) |
  | 12 | Lost connection with gateway server. (584167) |
  | 15 | Lost connection with world server. (584166) |
  | 16 | You are out of game time. (617189) |
  | 19 | This account has been disconnected (730766) |
  | 20 | You have been disconnected due to a critical transaction failure. (734720) |
  | any other | You've lost connection with the server. Reason `n` (630360) |

  The server sends it before it closes a world connection on purpose (`for_disconnect/1`).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct reason: 0

  @reasons %{
    logged_out_by_gm: 6,
    inactivity: 7,
    lost_user_server: 8,
    lost_gateway_server: 12,
    lost_world_server: 15,
    out_of_game_time: 16,
    account_disconnected: 19,
    critical_transaction_failure: 20
  }

  @doc "The reason code for `name` (see the table above)."
  @spec reason(atom()) :: non_neg_integer()
  def reason(name), do: Map.fetch!(@reasons, name)

  @doc """
  The reason to give for a disconnect the server chose (`{:disconnect, reason}` to the
  connection): a long time without input (`BezgelorProtocol.Inactivity`) has a text of its own;
  a sustained packet flood or a suspension (`BezgelorWorld.SuspensionKick`, whose
  reasons start "Your account has been") disconnect the account, as does the character's entry on another
  connection or that of another character of the account (`BezgelorProtocol.EntryHandover`); an arrival whose zone did not load, or whose
  saved progress could not be read, has lost the world server; any other kick comes from an administrator
  (`BezgelorWorld.Portal.kick_player/2`).
  """
  @spec for_disconnect(term()) :: non_neg_integer()
  def for_disconnect(:inactivity), do: reason(:inactivity)
  def for_disconnect(:packet_flood), do: reason(:account_disconnected)
  def for_disconnect(:replaced), do: reason(:account_disconnected)
  def for_disconnect(:other_character), do: reason(:account_disconnected)
  def for_disconnect("Your account has been" <> _), do: reason(:account_disconnected)
  def for_disconnect(:zone_not_loaded), do: reason(:lost_world_server)
  def for_disconnect(_reason), do: reason(:logged_out_by_gm)

  @impl true
  def opcode, do: :server_force_kick

  @impl true
  def write(%__MODULE__{} = p, writer), do: {:ok, PacketWriter.write_bits(writer, p.reason, 5)}
end
