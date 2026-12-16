FROM golang:1.26.5-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY *.go ./
RUN CGO_ENABLED=0 go test ./... && CGO_ENABLED=0 go build -trimpath -o /relay .

FROM scratch
COPY --from=build /relay /relay
COPY LICENSE-websocket /licenses/gorilla-websocket
USER 65532:65532
EXPOSE 8443
ENTRYPOINT ["/relay"]
