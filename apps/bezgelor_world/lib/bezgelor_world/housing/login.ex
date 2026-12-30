defmodule BezgelorWorld.Housing.Login do
  @moduledoc """
  Housing's part of every map entry (`BezgelorProtocol.MapEntry`, in the
  connection process):

  - `basics`: ServerHousingBasics (the player's residence id and privacy: a
    non-zero id is what makes `HousingLib.IsResidenceOwner` true and the
    recall menu offer House) and ServerHousingNeighbours (NexusForever
    `SendHousingBasics`, then the neighbour list);
  - `residence`, in a residence: its plug entities, ServerHousingResidences,
    ServerHousingPlots and decor (from the residence's zone instance, which the
    teleport already started) and the housing action bar (ServerShowActionBar
    FloatingSpellBar 1553: Landscape, Remodel, Crate, Vendor, List, Edit mode
    and Escape). The client stays on the loading screen of a housing world until
    it has a residence with its plots and no decor message is pending
    (0x1403e8000), so these go with the map entry, not after
    ClientEnteredWorld. The plugs go ahead of the plots, so that it waits for
    the house (`Zone.HousingHooks.snapshot/1`).
  """

  alias BezgelorProtocol.Packets.World.Housing, as: P
  alias BezgelorWorld.Housing
  alias BezgelorWorld.Housing.{Neighbours, Rules}

  require Logger

  @doc "`%{basics: [{opcode, payload}], residence: [{opcode, payload}]}`."
  @spec packets(map(), map()) :: %{basics: list(), residence: list()}
  def packets(character, spawn) do
    residence = Housing.login_residence(character)

    basics = [
      %P.ServerHousingBasics{
        residence_id: (residence && residence.id) || 0,
        privacy_flags: Rules.privacy_flags((residence && residence.privacy_level) || 0)
      },
      Neighbours.list_packet(character.id)
    ]

    %{
      basics: Enum.map(basics, &Housing.encode/1),
      residence: Enum.map(residence_packets(character, spawn), &Housing.encode/1)
    }
  rescue
    error ->
      Logger.warning("[Housing] map entry packets: #{Exception.message(error)}")

      %{
        basics: [
          Housing.encode(%P.ServerHousingBasics{}),
          Housing.encode(%P.ServerHousingNeighbours{})
        ],
        residence: []
      }
  end

  defp residence_packets(character, %{world_id: world_id} = spawn) do
    instance_id = Map.get(spawn, :instance_id) || 1

    # (A warplot battle's map has both sides' plots, and no action bar of housing.)
    battle? = world_id == BezgelorData.Warplots.battle_world()

    if instance_id != 1 and (battle? or BezgelorWorld.Instances.Rules.kind(world_id) in [:residence, :warplot_home]) do
      case GenServer.call(
             BezgelorWorld.Zone.Instance.via_tuple(world_id, instance_id),
             {:housing, :snapshot},
             10_000
           ) do
        {:ok, packets} when battle? ->
          packets

        {:ok, packets} when packets != [] ->
          packets ++ [%P.ServerShowActionBar{unit_id: BezgelorCore.EntityId.player(character.id)}]

        other ->
          Logger.warning(
            "[Housing] no residence in #{world_id}/#{instance_id} for #{character.name}: #{inspect(other)}"
          )

          []
      end
    else
      []
    end
  catch
    :exit, reason ->
      Logger.warning(
        "[Housing] residence snapshot for #{character.name}: #{inspect(reason, limit: 5)}"
      )

      []
  end

  defp residence_packets(_character, _spawn), do: []
end
