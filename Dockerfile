FROM elixir:1.17-alpine AS build

WORKDIR /app

RUN apk add --no-cache build-base git

COPY mix.exs mix.lock ./
RUN mix local.hex --force && mix local.rebar --force
RUN mix deps.get --only prod
RUN mix deps.compile

COPY lib lib
COPY config config

RUN MIX_ENV=prod mix release

FROM elixir:1.17-alpine AS app

RUN apk add --no-cache openssl ncurses-libs libstdc++

WORKDIR /app

COPY --from=build /app/_build/prod/rel/floor_control ./

ENV PORT=8080
EXPOSE 8080

CMD ["bin/floor_control", "start"]