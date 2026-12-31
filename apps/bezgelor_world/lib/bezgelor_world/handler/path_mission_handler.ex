defmodule BezgelorWorld.Handler.PathMissionHandler do
  @moduledoc """
  The client's path mission messages (NexusForever handles none of them),
  each read from the client's pack layout and passed to the player's zone
  instance (`BezgelorWorld.Zone.Instance.path_mission/3` ->
  `BezgelorWorld.Zone.PathHooks.client/4`):

    * ClientPathExplorerProgressReport (0x00F3) -> `{:progress_report, mission, node}`
    * ClientPathExplorerPowerMapProgress (0x00F9) -> `{:start_tracking, power_map}`
    * ClientCastPathExplorerSearching (0x0099) -> `{:search, clue_id, client_cast_id, radius_band}`
    * ClientPathScientistRequestScanbot (0x0180) -> `{:request_scanbot, profile}`
    * ClientPathScientistDismissScanbot (0x00F0) -> `:dismiss_scanbot`
    * ClientPathScientistDismissScanbotPathAction (0x015F) -> `:scan_with_scanbot`: despite its
      name, the message the client's path action sends while the scanbot is out (the Scan button
      and key, `PlayerPathLib.PathAction`; the client's function at 0x140571200 sends 0x015F then
      and the summon, 0x0180, otherwise), so it asks for a scan and never dismisses
    * ClientPathMissionAttemptScientistExperimentation (0x066A) -> `{:attempt_experiment, choices}`
    * ClientPathSettlerImprovementBuildTier (0x0670) -> `{:build_tier, group, tier}`
  """

  require Logger

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  @doc false
  def dispatch(payload, state, module, to_request) do
    session = state.session_data

    with {:ok, packet, _} <- module.read(PacketReader.new(payload)),
         guid when is_integer(guid) <- session[:entity_guid],
         world_id when is_integer(world_id) <- session[:world_id] do
      request = to_request.(packet)
      Logger.debug("[Path] #{inspect(module)} from #{guid}: #{inspect(request)}")
      Instance.path_mission({world_id, session[:instance_id] || 1}, guid, request)
    else
      {:error, reason} ->
        Logger.warning("[Path] Could not parse #{inspect(module)}: #{inspect(reason)}")

      _ ->
        Logger.debug("[Path] #{inspect(module)} while not in the world")
    end

    {:ok, state}
  end

  alias BezgelorProtocol.Packets.World, as: W

  for {name, module, fun} <- [
        {ProgressReport, W.ClientPathExplorerProgressReport,
         quote(do: fn p -> {:progress_report, p.path_mission_id, p.explorer_node_index} end)},
        {PowerMapProgress, W.ClientPathExplorerPowerMapProgress,
         quote(do: fn p -> {:start_tracking, p.path_explorer_power_map_id} end)},
        {Searching, W.ClientCastPathExplorerSearching,
         quote(
           do: fn p ->
             {:search, p.path_explorer_scavenger_clue_id, p.client_spell_cast_unique_id,
              p.search_radius_band}
           end
         )},
        {RequestScanbot, W.ClientPathScientistRequestScanbot,
         quote(do: fn p -> {:request_scanbot, p.scanbot_profile} end)},
        {DismissScanbot, W.ClientPathScientistDismissScanbot,
         quote(do: fn _ -> :dismiss_scanbot end)},
        {DismissScanbotPathAction, W.ClientPathScientistDismissScanbotPathAction,
         quote(do: fn _ -> :scan_with_scanbot end)},
        {AttemptExperimentation, W.ClientPathMissionAttemptScientistExperimentation,
         quote(do: fn p -> {:attempt_experiment, p.choices} end)},
        {BuildTier, W.ClientPathSettlerImprovementBuildTier,
         quote(do: fn p -> {:build_tier, p.path_settler_improvement_group_id, p.build_tier} end)}
      ] do
    defmodule Module.concat(__MODULE__, name) do
      @moduledoc "#{inspect(module)} -> the player's zone instance."
      @behaviour BezgelorProtocol.Handler

      @impl true
      def handle(payload, state),
        do:
          BezgelorWorld.Handler.PathMissionHandler.dispatch(
            payload,
            state,
            unquote(module),
            unquote(fun)
          )
    end
  end
end
