# syntax=docker/dockerfile:1
# Static Go binary on distroless: no shell, no package manager, non-root.
FROM golang:1.26.10 AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/api ./cmd/api

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/api /api
# tzdata for Africa/Accra is embedded via time/tzdata (see cmd/api).
USER nonroot:nonroot
EXPOSE 8080
ENTRYPOINT ["/api"]
