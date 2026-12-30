defmodule BezgelorWorld.Warplots.Field do
  @moduledoc """
  The two warplots on the battle map (world 1610), pure but for `sides/2` and `permissions/2`, which read the database.

  A side is a copy of its warparty's warplot as it stands when the match is made: the plugs of its plots, put on the
  plots of the side's own property (HousingPropertyInfo 97 Red, 98 Blue), whose plot of each index is of the same kind as
  the one at home. Nothing that happens to it in the battle is written back. Its decor stays at home.

  A side whose warparty has nothing built, or that has no warparty (a match a GM starts for few players), plays with
  `default_layout/0`, one plug of each kind, so that there is something to fight for.

  The client keeps a player on the loading screen of a housing map until it has residences with their plots, so
  `packets/1` goes with the map entry, as a residence's snapshot does (`Zone.HousingHooks.snapshot/1`).
  """

  alias BezgelorData.Warplots, as: Data
  alias BezgelorDb.Warplots, as: Db
  alias BezgelorProtocol.Packets.World.Housing, as: P
  alias BezgelorWorld.Housing.Residence
  alias BezgelorWorld.Housing.Rules, as: HousingRules
  alias BezgelorWorld.Warplots
  alias BezgelorWorld.Zone.HousingHooks

  @teams [0, 1]
  @properties %{0 => :red, 1 => :blue}

  # Residence ids of the sides of a battle: apart from every row of the database, whose ids count from 1.
  @side_ids %{0 => 0x7000_0000, 1 => 0x7000_0001}

  # Plug entities of the second side: the plots are 0 to 8.
  @guid_step 16

  # Teleport Center, Warbot Factory, Silo, Bunker, Aggressorbot Factory, Orbital Laser, Boss Summoner: the basic
  # variants, by plot index (4 is the vehicle plot).
  @default_layout %{1 => 338, 2 => 336, 3 => 333, 5 => 413, 6 => 399, 7 => 329, 8 => 408}

  @type side :: %{
          guild_id: integer() | nil,
          name: String.t() | nil,
          default?: boolean(),
          layout: %{non_neg_integer() => pos_integer()},
          residence: map()
        }

  @doc "The plugs of a side with nothing built, `%{plot index => HousingPlugItem}`."
  def default_layout, do: @default_layout

  @doc """
  The sides of a battle: `warparties` is `%{0 => guild id | nil, 1 => guild id | nil}`. The options are those a GM gives
  a match of their own: `default: true` puts the default plugs on both sides.
  """
  @spec sides(%{(0..1) => integer() | nil}, map()) :: %{(0..1) => side()}
  def sides(warparties, opts \\ %{}) do
    Map.new(@teams, fn team ->
      guild_id = warparties[team]
      home = guild_id && load(guild_id)
      {team, side(team, guild_id, if(opts[:default], do: nil, else: home), home && home.name)}
    end)
  end

  defp load(guild_id),
    do: with(%{id: id} <- Db.get_by_guild(guild_id), do: BezgelorDb.Housing.load(id))

  @doc "One side, from the residence row of its warparty's warplot (nil: the default plugs)."
  @spec side(0..1, integer() | nil, struct() | nil, String.t() | nil) :: side()
  def side(team, guild_id, home, name) do
    built = if home, do: layout(home.plots), else: %{}
    default? = built == %{}
    layout = if default?, do: @default_layout, else: built

    %{
      guild_id: guild_id,
      name: name,
      default?: default?,
      layout: layout,
      residence: residence(team, name, layout)
    }
  end

  @doc "The plugs of a warplot's plots that play in a battle: `%{index => HousingPlugItem}`."
  @spec layout(Enumerable.t()) :: %{non_neg_integer() => pos_integer()}
  def layout(plots),
    do:
      for(p <- plots, Data.battle_plug(p.plug_item_id), into: %{}, do: {p.index, p.plug_item_id})

  defp residence(team, name, layout) do
    property = Data.battle_property(@properties[team])
    {foundation_plot, foundation_plug} = Data.foundation()
    layout = Map.put(layout, foundation_plot, foundation_plug)
    # A warplot's plugs all stand the way its property faces, as at home (`Zone.HousingHooks`).
    facing = BezgelorData.Housing.property(property).housingFacingEnum

    plots =
      for plot <- HousingRules.default_plots(property), into: %{} do
        {plot.index,
         Map.merge(plot, %{
           plug_item_id: Map.get(layout, plot.index, 0),
           plug_facing: facing,
           build_state: HousingRules.build_complete(),
           upkeep_expires_at: nil
         })}
      end

    HousingRules.default_remodel()
    |> Map.merge(Map.new(Residence.columns(), &{&1, nil}), fn _key, default, nil -> default end)
    |> Map.merge(%{
      id: @side_ids[team],
      owner_id: nil,
      # (Not the warparty's: the client would offer its members the Landscape window of their own warplot here.)
      guild_owner_id: nil,
      property_info_id: property,
      name: name || "",
      privacy_level: 0,
      flags: 0,
      resource_sharing: 0,
      garden_sharing: 0,
      plots: plots,
      decor: %{},
      neighbours: %{}
    })
  end

  @doc "The packets of the map entry: both sides' plugs, the two residences and their plots. None without sides."
  @spec packets(%{(0..1) => side()} | nil) :: [struct()]
  def packets(nil), do: []

  def packets(sides) do
    residences = for team <- @teams, do: sides[team].residence
    now = DateTime.utc_now()

    Enum.flat_map(@teams, &HousingHooks.plug_entities(sides[&1].residence, &1 * @guid_step)) ++
      [
        %P.ServerHousingResidences{
          residences: Enum.map(residences, &Residence.packet_residence/1)
        }
      ] ++
      for(
        r <- residences,
        do: %P.ServerHousingPlots{
          residence_id: r.id,
          plots: Residence.packet_plots(r, now, settled: true)
        }
      )
  end

  @doc "Whose warplot a side is, for the players' chat."
  @spec title(side(), 0..1) :: String.t()
  def title(%{name: name}, _team) when is_binary(name) and name != "", do: name
  def title(_side, team), do: if(team == 0, do: "Red Team", else: "Blue Team")

  @doc "The mask of a character's rank in the warparty of a side; every permission for a side that has none."
  @spec permissions(side(), integer()) :: non_neg_integer()
  def permissions(%{guild_id: nil}, _character_id), do: 0xFFFF_FFFF

  def permissions(%{guild_id: guild_id}, character_id) do
    case Warplots.relation(guild_id, character_id) do
      {:warparty, mask} -> mask
      :visitor -> 0
    end
  end
end
