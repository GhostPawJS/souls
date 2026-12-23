# Builds the static Linux executable: docker build -f scripts/release/linux.Dockerfile -o out .
FROM ocaml/opam:alpine-ocaml-5.4 AS build
RUN opam install --yes dune
WORKDIR /home/opam/souls
COPY --chown=opam dune-project dune-workspace dune ./
COPY --chown=opam vendor vendor
COPY --chown=opam core core
COPY --chown=opam native native
COPY --chown=opam bin bin
ARG TARGETARCH
RUN --mount=type=cache,id=souls-$TARGETARCH,target=/home/opam/souls/_build,uid=1000,sharing=locked SOULS_STATIC=1 opam exec -- dune build --profile release ./bin/main.exe && strip -o /tmp/ghostpaw-souls _build/default/bin/main.exe

FROM scratch
COPY --from=build /tmp/ghostpaw-souls /ghostpaw-souls
