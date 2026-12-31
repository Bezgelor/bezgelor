defmodule BezgelorProtocol.Handler.CastSpellHandler do
  @moduledoc """
  Handles ClientCastSpell (0x009A), ClientCastSpellContinuous (0x04DB) and
  ClientMoveToCast (0x009B).

  Layouts (NexusForever; ClientMoveToCast from the client's pack at 0x140093950):

  ```
  ClientCastSpell:           ClientSpellCastUniqueId uint32, BagIndex uint16,
                             TargetUnitId uint32, ButtonPressed bit
  ClientCastSpellContinuous: BagIndex uint16, TargetUnitId uint32, ButtonPressed bit
  ClientMoveToCast:          ClientSpellCastUniqueId uint32, BagIndex uint16,
                             Position (3 x float32)
  ```

  ClientMoveToCast is the press of a ground-targeted ability: the client sends it
  instead of ClientCastSpell when the spell's Spell4TargetMechanics targetType is 4
  (0x14039ab8c in its cast function 0x14039a0ec), with the point the player placed
  (+0x6D10) and no target or button bit. The cast is aimed at that point
  (`ground_position`, see `BezgelorWorld.Spell.Caster`).

  The client never names a spell: BagIndex is a slot of the Ability inventory,
  whose item is the Spell4Base (see `BezgelorProtocol.AbilityPackets`). The cast
  itself runs in the player's zone instance (`Zone.Instance.cast_spell/3`).
  A ClientCastSpell's cast is answered with ServerSpellConfirmCast rather than
  ServerSpellStart (`confirm_cast`, see `confirm_cast?/1`).

  A ClientCastSpellContinuous release (ButtonPressed = false) doesn't cast, as in
  NexusForever; it goes to the zone as a release (`Zone.Instance.release_spell/3`),
  which fires a charging ChargeRelease spell (Charged Shot) and ends the hold of a
  key.

  The client sends ClientCastSpellContinuous once when an ability key goes down
  and once when it comes up, and nothing in between (its press function
  0x1403bd3d0 returns early for a key already in its held list). The press of a
  class ability is therefore marked `hold: true`, unless the player turned "Hold
  down a key to continuously cast an ability" off (casting flag 0x2, see
  `hold_to_continue_casting?/1`): the zone repeats it until the release
  (`Zone.Instance`, `:held_cast`).

  A ClientCastSpell comes from the client's cast function (0x14039a040, the one call
  of the 0x009A pack), whose ButtonPressed is set when the cvar
  spell.useButtonDownForAbilities (default on) is off or an action bar button is down
  (+0x6364, set by the button's press, 0x1405c9900), and clear otherwise: the mount key
  binding's cast is sent with it clear. Such a press goes to the zone as `released`,
  which casts it unless a ChargeRelease spell of it is charging or it is the mount
  key's toggle (`Zone.Instance`).

  With "Hold down a key to continuously cast an ability" off, the client also sends it
  to fire a charging ChargeRelease spell (Charged Shot), and that packet looks like the
  one that started the charge: ButtonPressed is set in both, for +0x6364 is cleared only
  after the button's release was handled. Which presses it sends depends on "press and
  hold a key rather than double-tapping" (casting flag 0x8), so the request says how the
  key works (`charge_key`), and `BezgelorWorld.Spell.Caster` tells the two apart:

    * `:hold` (on): one packet as the key goes down (0x1403bdb90), one as it comes up
      (0x1403be120);
    * `:toggle` (off): one packet per tap, as the key comes up (0x1403bd6d0).
  """

  @behaviour BezgelorProtocol.Handler
  @compile {:no_warn_undefined, [BezgelorWorld.Zone.Instance, BezgelorWorld.BugReport.Activity]}

  alias BezgelorProtocol.{AbilityPackets, Opcode, PacketReader}
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance

  require Logger

  @impl true
  def handle(payload, state), do: handle_cast_packet(:client_cast_spell, payload, state)

  @doc "Parse a cast packet for the given opcode."
  @spec read(atom(), binary()) :: {:ok, map()} | {:error, term()}
  def read(:client_cast_spell, payload) do
    reader = PacketReader.new(payload)

    with {:ok, client_cast_id, reader} <- PacketReader.read_uint32(reader),
         {:ok, rest} <- read_common(reader) do
      {:ok, Map.put(rest, :client_cast_id, client_cast_id)}
    end
  end

  def read(:client_cast_spell_continuous, payload) do
    with {:ok, rest} <- read_common(PacketReader.new(payload)),
         do: {:ok, rest |> Map.put(:client_cast_id, 0) |> Map.put(:continuous, true)}
  end

  def read(:client_move_to_cast, payload) do
    reader = PacketReader.new(payload)

    with {:ok, client_cast_id, reader} <- PacketReader.read_uint32(reader),
         {:ok, bag_index, reader} <- PacketReader.read_uint16(reader),
         {:ok, x, reader} <- PacketReader.read_float32(reader),
         {:ok, y, reader} <- PacketReader.read_float32(reader),
         {:ok, z, _reader} <- PacketReader.read_float32(reader) do
      {:ok,
       %{
         client_cast_id: client_cast_id,
         bag_index: bag_index,
         target_id: 0,
         button_pressed: true,
         ground_position: {x, y, z}
       }}
    end
  end

  defp read_common(reader) do
    with {:ok, bag_index, reader} <- PacketReader.read_uint16(reader),
         {:ok, target_id, reader} <- PacketReader.read_uint32(reader),
         {:ok, pressed, _reader} <- PacketReader.read_bit(reader) do
      {:ok, %{bag_index: bag_index, target_id: target_id, button_pressed: pressed == 1}}
    end
  end

  @doc false
  # Shared by CastSpellContinuousHandler (handlers aren't told their opcode).
  def handle_cast_packet(opcode, payload, state) do
    case read(opcode, payload) do
      {:ok, cast} ->
        case kind(cast) do
          :press -> dispatch(cast, state)
          :press_or_release -> dispatch(Map.put(cast, :released, true), state)
          :release -> release(cast, state)
        end

      {:error, reason} ->
        Logger.warning("[Cast] Failed to parse #{Opcode.name(opcode)}: #{inspect(reason)}")
        {:ok, state}
    end
  end

  @doc """
  What a parsed cast packet asks for. With ButtonPressed set it is a press. With it
  clear, a packet without a cast id (ClientCastSpellContinuous) is a key's release;
  a ClientCastSpell is a press made with no action bar button down (the mount key
  sends its press so), which the zone tells from a charging spell's release.
  """
  @spec kind(map()) :: :press | :press_or_release | :release
  def kind(%{button_pressed: true}), do: :press
  def kind(%{client_cast_id: id}) when is_integer(id) and id > 0, do: :press_or_release
  def kind(_cast), do: :release

  defp release(cast, state) do
    session = state.session_data

    with base when is_integer(base) <- AbilityPackets.learned_at(session[:abilities] || [], cast.bag_index),
         world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      ZoneInstance.release_spell({world_id, session[:instance_id] || 1}, guid, base)
    end

    {:ok, state}
  end

  defp dispatch(cast, state) do
    session = state.session_data

    with base when is_integer(base) <- ability_at(session, cast.bag_index),
         world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      # combat.cast: a per-minute rollup per character (a debug row while toggled on).
      Bezgelor.Events.emit(:combat_cast, %{
        character_id: session[:character_id],
        world_id: world_id,
        instance_id: session[:instance_id] || 1,
        spell4_base_id: base,
        target: cast.target_id
      })

      # The last casts, for a bug report's context (BezgelorWorld.BugReport.Activity).
      BezgelorWorld.BugReport.Activity.cast(session[:character_id], base, cast.target_id)

      request = %{
        spell4_base_id: base,
        tier: 1,
        target_id: cast.target_id,
        client_cast_id: cast.client_cast_id,
        confirm_cast: confirm_cast?(cast),
        # Queued only near the end of the global cooldown (`BezgelorWorld.Spell.Caster`).
        queue_window: true
      }

      # Which of a charge's two ClientCastSpells this is, the zone tells by how its key works.
      request =
        if cast.client_cast_id > 0,
          do: Map.put(request, :charge_key, charge_key(session)),
          else: request

      request =
        case cast do
          %{ground_position: position} -> Map.put(request, :ground_position, position)
          _ -> request
        end

      # A held class ability key (not a mount or a recall): the zone repeats the press.
      request =
        if Map.get(cast, :continuous, false) and cast.bag_index < AbilityPackets.mount_slot_base() and
             hold_to_continue_casting?(session),
           do: Map.put(request, :hold, true),
           else: request

      # ButtonPressed clear on a ClientCastSpell: a press made with no action bar button
      # down (the mount key's). The zone tells a charging spell's release and the mount
      # key's toggle from a cast.
      request =
        if cast[:released],
          do:
            Map.merge(request, %{
              released: true,
              mount_slot: mount_slot?(cast.bag_index),
              falling: BezgelorProtocol.Falling.speed(session)
            }),
          else: request

      ZoneInstance.cast_spell({world_id, session[:instance_id] || 1}, guid, request)
    else
      _ -> Logger.warning("[Cast] Ignoring cast for unknown ability slot #{cast.bag_index}")
    end

    {:ok, state}
  end

  # The casting options (ClientOptions type 0, ClientCombatOptions' first 4 bits). The
  # client's setters (0x1403f7480, 0x1403f7580) write flag 0x2 to the cvar
  # spell.holdToContinueCasting and 0x8 to spell.useButtonDownForAbilities: NexusForever's
  # CastingOptionFlags names the two the other way round. The key's release goes out only
  # while spell.holdToContinueCasting is on (0x1405c9900), so a hold starts only then; and
  # turning spell.useButtonDownForAbilities off clears the client's held keys without
  # releases. Both are on by default, so a session not told yet holds.
  @hold_to_continue_casting 0x2
  @button_down_for_abilities 0x8

  @doc false
  def hold_to_continue_casting?(session), do: casting_flag?(session, @hold_to_continue_casting)

  @doc false
  # Do the casting options keep the client's held keys (both flags on)? Without either the
  # client sends no release for a held key.
  def keeps_held_keys?(session),
    do: casting_flag?(session, @hold_to_continue_casting) and casting_flag?(session, @button_down_for_abilities)

  @doc false
  # How the key of a ChargeRelease ability works when it is sent as ClientCastSpell.
  def charge_key(session),
    do: if(casting_flag?(session, @button_down_for_abilities), do: :hold, else: :toggle)

  defp casting_flag?(session, flag) do
    case get_in(session, [:options, 0]) do
      value when is_integer(value) -> Bitwise.band(value, flag) != 0
      _ -> true
    end
  end

  # The client made its own spell object for a ClientCastSpell (it carries the object's id,
  # ClientSpellCastUniqueId): the cast is answered with ServerSpellConfirmCast
  # (`BezgelorWorld.Spell.Caster`, #393). ClientCastSpellContinuous carries no id.
  @doc false
  # Shared with ClientCastObjectiveAbility (`BezgelorWorld.Handler.QuestHandler`), whose press
  # makes the same client spell object (0x1403988d0).
  def confirm_cast?(%{client_cast_id: id}) when is_integer(id) and id > 0, do: true

  def confirm_cast?(_cast), do: false

  defp mount_slot?(bag_index),
    do: bag_index >= AbilityPackets.mount_slot_base() and bag_index < AbilityPackets.system_slot_base()

  # Class abilities fill the Ability slots from 0, mount spells from
  # AbilityPackets.mount_slot_base(), the recall spells (the Recall button, Recall: House,
  # the housing bar's Escape) from AbilityPackets.system_slot_base(), and the teleports a
  # Transmat Coordinates item taught at their fixed slots (503 Thayd, 504 Illium), for a
  # character that has learned them (issue 916).
  @doc false
  def ability_at(session, bag_index) do
    mount_base = AbilityPackets.mount_slot_base()
    system_base = AbilityPackets.system_slot_base()
    transmat = AbilityPackets.transmat_base_at(bag_index)

    cond do
      transmat != nil ->
        if transmat in AbilityPackets.transmat_abilities(%{id: session[:character_id]}),
          do: transmat

      bag_index >= system_base ->
        Enum.at(AbilityPackets.system_abilities(), bag_index - system_base)

      bag_index >= mount_base ->
        Enum.at(session[:mount_abilities] || [], bag_index - mount_base)

      true ->
        AbilityPackets.learned_at(session[:abilities] || [], bag_index)
    end
  end
end
