# 1. Fáze: Sestavení Flutter Web aplikace
FROM ghcr.io/cirruslabs/flutter:stable AS build

WORKDIR /app

COPY pubspec.yaml pubspec.lock ./
RUN flutter pub get

COPY analysis_options.yaml ./
COPY lib ./lib
COPY web ./web
COPY assets ./assets

RUN flutter build web --release

# 2. Fáze: Lehký Nginx webový server + reverse proxy na backend
FROM nginx:1.27-alpine

COPY --from=build /app/build/web /usr/share/nginx/html
COPY docker/nginx.conf /etc/nginx/conf.d/default.conf

EXPOSE 80
