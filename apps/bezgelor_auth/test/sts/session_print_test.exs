defmodule BezgelorAuth.Sts.SessionPrintTest do
  @moduledoc "A login session that is printed, as a crash at LOG_LEVEL=debug does, shows none of its keys."

  use ExUnit.Case, async: true

  alias BezgelorAuth.Sts.Session

  @moduletag :no_client_data

  test "a printed session keeps its keys and tokens" do
    session = %Session{
      state: :key_exchanged,
      srp6_server: "secret-1",
      session_key: "secret-2",
      game_token: "secret-3",
      game_token_raw: "secret-4",
      client_encryption: "secret-5",
      server_encryption: "secret-6"
    }

    printed = inspect(session)
    assert printed =~ "key_exchanged"
    refute printed =~ "secret-"
  end
end
