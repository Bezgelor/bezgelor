defmodule BezgelorWorld.Handler.SpecHandler do
  @moduledoc """
  The Limited Action Set messages the client sends, forwarded to the player's
  zone instance (`BezgelorWorld.Zone.SpecHooks`), which owns the rules, the
  state and the answers:

    * ClientRequestActionSetChanges (0x00B1) - the builder's Save: abilities,
      ability tiers, new AMPs (`Changes`)
    * ClientSetSpec (0x0174) - switch action set (`SetSpec`)
    * ClientSetStance (0x016F) - choose a stance (`SetStance`)
    * ClientRespecAmps (0x0151) - take AMPs back out for credits (`Respec`)
    * ClientCommitAmpSpec (0x01A2) - the whole AMP list (`CommitAmps`)
    * ClientPrimalMatrixSave (0x0072) - Primal Matrix nodes bought (`SaveMatrix`)
    * ClientNonSpellActionSetChanges (0x016A) - an item, macro or game
      command on an action bar (`NonSpell`)

  Handlers aren't told their opcode, so each message has a module,
  registered in `BezgelorWorld.HandlerRegistration`. Replaces the earlier
  protocol-layer handler, which saved the abilities without the rest.
  """

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  require Logger

  @doc false
  # Parse `payload` with `module` and forward `build.(message)` to the zone.
  def dispatch(module, payload, state, build) do
    session = state.session_data

    with {:ok, message, _reader} <- module.read(PacketReader.new(payload)),
         world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      Logger.debug("[Ability] #{inspect(module)} from #{guid}: #{inspect(message)}")
      Instance.spec_request({world_id, session[:instance_id] || 1}, guid, build.(message))
    else
      {:error, reason} -> Logger.warning("[Ability] could not parse #{inspect(module)}: #{inspect(reason)}")
      _ -> Logger.debug("[Ability] #{inspect(module)} while not in the world")
    end

    {:ok, state}
  end

  defmodule Changes do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges

    @impl true
    def handle(payload, state),
      do: BezgelorWorld.Handler.SpecHandler.dispatch(ClientRequestActionSetChanges, payload, state, &{:changes, &1})
  end

  defmodule SetSpec do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorProtocol.Packets.World.ClientSetSpec

    @impl true
    def handle(payload, state),
      do: BezgelorWorld.Handler.SpecHandler.dispatch(ClientSetSpec, payload, state, &{:set_spec, &1.spec_index})
  end

  defmodule SetStance do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorProtocol.Packets.World.ClientSetStance

    @impl true
    def handle(payload, state),
      do: BezgelorWorld.Handler.SpecHandler.dispatch(ClientSetStance, payload, state, &{:set_stance, &1.innate_index})
  end

  defmodule Respec do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorProtocol.Packets.World.ClientRespecAmps

    @impl true
    def handle(payload, state),
      do: BezgelorWorld.Handler.SpecHandler.dispatch(ClientRespecAmps, payload, state, &{:respec, &1})
  end

  defmodule CommitAmps do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorProtocol.Packets.World.ClientCommitAmpSpec

    @impl true
    def handle(payload, state),
      do: BezgelorWorld.Handler.SpecHandler.dispatch(ClientCommitAmpSpec, payload, state, &{:commit_amps, &1})
  end

  defmodule SaveMatrix do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorProtocol.Packets.World.ClientPrimalMatrixSave

    @impl true
    def handle(payload, state),
      do: BezgelorWorld.Handler.SpecHandler.dispatch(ClientPrimalMatrixSave, payload, state, &{:save_matrix, &1})
  end

  defmodule NonSpell do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorProtocol.Packets.World.ClientNonSpellActionSetChanges

    @impl true
    def handle(payload, state),
      do:
        BezgelorWorld.Handler.SpecHandler.dispatch(ClientNonSpellActionSetChanges, payload, state, &{:shortcut, &1})
  end
end
