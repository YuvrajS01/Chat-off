FROM golang:1.27-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY *.go ./
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /tacitly-server .
RUN mkdir -p /data

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /tacitly-server /tacitly-server
COPY --from=build --chown=nonroot:nonroot /data /data
ENV TACITLY_DATA=/data
VOLUME /data
EXPOSE 8480
HEALTHCHECK --interval=30s --timeout=4s CMD ["/tacitly-server", "-health"]
ENTRYPOINT ["/tacitly-server"]
