defmodule BezgelorProtocol.Handler.OptionsHandler do
  @moduledoc """
  Handles ClientOptions packets (opcode 0x012B).

  Sent by the client when game options/settings change.

  ## Packet Structure (from NexusForever)

  - Type: uint32 (OptionType enum)
  - NewValue: uint32

  ## OptionType Values

  - Casting: NewValue is a bitmask of CastingOptionFlags; with flag 0x2
    (spell.holdToContinueCasting) or 0x8 (spell.useButtonDownForAbilities) off the
    client sends no release for a held key, so the zone lets go of the player's held
    ability keys (`BezgelorWorld.Zone.Instance.end_held_casts/2`)
  - SharedChallenge (1): what a group member's challenge does, 0 starts it, 1 asks, 2 ignores it
    (`ChallengesLib.SharedChallengePreference`). The client shows every offer it gets, so the zone keeps
    the preference (`BezgelorWorld.Zone.PlayerChallenges.share_preference/3`) and holds an offer back
  - Other types have their own interpretations
  """

  @behaviour BezgelorProtocol.Handler
  @compile {:no_warn_undefined, [BezgelorWorld.Zone.Instance]}

  alias BezgelorProtocol.Handler.CastSpellHandler
  alias BezgelorProtocol.PacketReader

  require Logger

  @shared_challenge 1

  @impl true
  def handle(payload, state) do
    reader = PacketReader.new(payload)

    with {:ok, option_type, reader} <- PacketReader.read_uint32(reader),
         {:ok, new_value, _reader} <- PacketReader.read_uint32(reader) do
      Logger.debug(
        "[Options] Type: #{option_type}, Value: #{new_value}"
      )

      # Store option in session for reference
      options = get_in(state.session_data, [:options]) || %{}
      options = Map.put(options, option_type, new_value)
      state = put_in(state.session_data[:options], options)

      if option_type == 0 and not CastSpellHandler.keeps_held_keys?(state.session_data),
        do: end_held_casts(state.session_data)

      if option_type == @shared_challenge, do: tell_shared_challenges(state.session_data)

      # TODO: Persist options to database

      {:ok, state}
    else
      {:error, reason} ->
        Logger.warning("[Options] Failed to parse: #{inspect(reason)}")
        {:ok, state}
    end
  end

  # A casting option the held keys need went off: with 0x8 off the client forgets its held
  # keys without sending their releases (0x1403f7580), with 0x2 off it sends no releases
  # (0x1405c9900). The zone lets them go.
  defp end_held_casts(session) do
    with world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid],
         do: BezgelorWorld.Zone.Instance.end_held_casts({world_id, session[:instance_id] || 1}, guid)
  end

  @doc false
  # The zone the player is in hears their preference for shared challenges: when the client sends it, and again in
  # every zone they enter (`WorldEntryHandler`), as the client sends it once.
  def tell_shared_challenges(session) do
    with value when is_integer(value) <- get_in(session, [:options, @shared_challenge]),
         world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid],
         do:
           BezgelorWorld.Zone.Instance.activity(
             {world_id, session[:instance_id] || 1},
             guid,
             {:shared_challenges, value}
           )
  end

  @doc false
  # The player's combat options, kept in the session with the other options. Keys: an OptionType
  # number (0, the casting options, as ClientOptions sends it) or the atoms `:combat_log_disable_others`
  # (0 or 1) and `:combat_log_disables` (14 bits). They are kept, not used: the client filters its own
  # combat log and sends the values again after every world change and when they change.
  def put_option(state, key, value) do
    options = get_in(state.session_data, [:options]) || %{}
    put_in(state.session_data[:options], Map.put(options, key, value))
  end

  defmodule CombatOptions do
    @moduledoc """
    ClientCombatOptions (0x00D5): after every world change the client sends its
    combat preferences together, 19 bits (3 bytes): the casting options (4 bits,
    OptionType 0 of ClientOptions), whether the combat log hides other players
    (1 bit, 0 or 1 as in ClientCombatLogDisableOthers) and the combat log
    categories it hides (14 bits, as ClientCombatLogDisables). The client
    filters its own log; the server keeps the values in the session and does
    not use them.
    """
    @behaviour BezgelorProtocol.Handler

    alias BezgelorProtocol.Handler.OptionsHandler
    alias BezgelorProtocol.PacketReader

    require Logger

    @impl true
    def handle(payload, state) do
      r = PacketReader.new(payload)

      with {:ok, casting, r} <- PacketReader.read_bits(r, 4),
           {:ok, others, r} <- PacketReader.read_bits(r, 1),
           {:ok, disables, _r} <- PacketReader.read_bits(r, 14) do
        {:ok,
         state
         |> OptionsHandler.put_option(0, casting)
         |> OptionsHandler.put_option(:combat_log_disable_others, others)
         |> OptionsHandler.put_option(:combat_log_disables, disables)}
      else
        {:error, reason} ->
          Logger.warning("[Options] Failed to parse ClientCombatOptions: #{inspect(reason)}")
          {:ok, state}
      end
    end
  end

  defmodule CombatLogDisableOthers do
    @moduledoc "ClientCombatLogDisableOthers (0x0248): u32 (0 or 1), the combat log hides other players' entries."
    @behaviour BezgelorProtocol.Handler

    require Logger

    @impl true
    def handle(<<value::little-32, _::binary>>, state),
      do: {:ok, BezgelorProtocol.Handler.OptionsHandler.put_option(state, :combat_log_disable_others, value)}

    def handle(payload, state) do
      Logger.warning("[Options] Failed to parse ClientCombatLogDisableOthers: #{byte_size(payload)} bytes")
      {:ok, state}
    end
  end

  defmodule CombatLogDisables do
    @moduledoc "ClientCombatLogDisables (0x0249): u32, a bit per combat log category the log hides."
    @behaviour BezgelorProtocol.Handler

    require Logger

    @impl true
    def handle(<<value::little-32, _::binary>>, state),
      do: {:ok, BezgelorProtocol.Handler.OptionsHandler.put_option(state, :combat_log_disables, value)}

    def handle(payload, state) do
      Logger.warning("[Options] Failed to parse ClientCombatLogDisables: #{byte_size(payload)} bytes")
      {:ok, state}
    end
  end
end
