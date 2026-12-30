defmodule BezgelorWorld.Handler.GameCommandHandler do
  @moduledoc """
  ClientGameCommand (0x0096): the client's GameCommand buttons (the recall
  menu's entries, the housing bar's Escape). NexusForever defines the message
  (ClientSpellCastUniqueId u32, AbilityItemIndex 4, LimitedActionSetId 4,
  TargetUnitId u32, Position) and has no handler.

  The recall menu's entries are GameCommand ids (the client's registration,
  `0x14070b2de`): BindPoint 0x12, House (GoToHouse) 0x13, EscapeHouse 0x14
  (the housing bar's content 20), Warplot 0x15, Illium 0x1c, Thayd 0x1d; each
  names a spell through GameFormula (778 GoToHouse: Spell4 38408; 801
  EscapeHouse: 41323; 838 Warplot: 42408). Which field carries the command id isn't settled
  (docs/research/2026-10-11-housing.md, open question): this reads the first
  u32 as the command when it is one of those ids (designed), starts the
  command's spell in the player's zone, and logs every message at info so the
  client test shows what arrives.

  A button of a bar the server shows (ServerShowActionBar: an ActionBarSet aura's bar, the
  Engineer's bot bar) sends this message too, seen in the client: the first u32 is then the
  client's cast counter, the 4-bit fields the button (index) and the bar (its ShortcutSet:
  0 vehicle, 1 pet bar), the target the player's target, and Position the point the button's
  reticle was placed at (Go To Location). Such a press casts the button's spell
  (`Zone.Instance.bar_button/3`) and is not read as a command.
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Recall

  require Logger

  @bind_point 0x12
  @go_to_house 0x13
  @escape_house 0x14
  @go_to_warplot 0x15

  @impl true
  def handle(payload, state) do
    r = PacketReader.new(payload)

    with {:ok, first, r} <- PacketReader.read_bits(r, 32),
         {:ok, index, r} <- PacketReader.read_bits(r, 4),
         {:ok, set, r} <- PacketReader.read_bits(r, 4),
         {:ok, target, r} <- PacketReader.read_bits(r, 32) do
      session = state.session_data

      Logger.info(
        "[GameCommand] #{session[:character_name]}: first #{first} (0x#{Integer.to_string(first, 16)}), " <>
          "index #{index}, set #{set}, target #{target}"
      )

      button = %{
        set: set,
        index: index,
        target: target,
        position: position(r),
        client_cast_id: first
      }

      if bar_button(session, button) != :cast, do: command(first, session)
      {:ok, state}
    else
      {:error, reason} ->
        Logger.warning("[GameCommand] could not read: #{inspect(reason)}")
        {:ok, state}
    end
  end

  defp command(@bind_point, session),
    do: started(session, Recall.start(session, :recall_bind, 0), :bind_point)

  defp command(@go_to_house, session), do: started(session, house(session), :go_to_house)

  defp command(@escape_house, session),
    do: started(session, Recall.cast_spell(session, escape_spell(), 0), :escape_house)

  defp command(@go_to_warplot, session), do: started(session, warplot(session), :go_to_warplot)

  defp command(_other, _session), do: :ok

  defp bar_button(session, button) do
    with world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      BezgelorWorld.Zone.Instance.bar_button({world_id, session[:instance_id] || 1}, guid, button)
    end
  catch
    # The zone went (a world change in flight): not a bar press then.
    :exit, _ -> :none
  end

  # Position: three floats, or nil when the message ends before them.
  defp position(r) do
    with {:ok, x, r} <- PacketReader.read_float32(r),
         {:ok, y, r} <- PacketReader.read_float32(r),
         {:ok, z, _r} <- PacketReader.read_float32(r),
         do: {x, y, z},
         else: (_ -> nil)
  end

  defp house(session) do
    case BezgelorWorld.Housing.house_destination(session[:character_id]) do
      {:ok, _} -> Recall.cast_spell(session, house_spell(), 0)
      error -> error
    end
  end

  defp warplot(session) do
    case BezgelorWorld.Warplots.warparty(session[:character_id]) do
      %{} -> Recall.cast_spell(session, warplot_spell(), 0)
      nil -> {:error, :no_warparty}
    end
  end

  defp started(session, result, what) do
    case result do
      :ok ->
        Logger.info("[GameCommand] #{session[:character_name]} #{what}")

      {:error, reason} ->
        Logger.warning("[GameCommand] #{session[:character_name]} #{what} refused: #{reason}")
    end
  end

  # GameFormula 778 / 801 / 838 dataint0.
  defp house_spell, do: formula(778, 38_408)
  defp escape_spell, do: formula(801, 41_323)
  defp warplot_spell, do: formula(838, 42_408)

  defp formula(id, default) do
    case BezgelorData.Store.get_game_formula(id) do
      {:ok, %{dataint0: spell}} when is_integer(spell) and spell > 0 -> spell
      _ -> default
    end
  rescue
    _ -> default
  end
end
