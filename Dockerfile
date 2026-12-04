# Lightweight wrapper Dockerfile for Spaceship Hyperlift.
# Hyperlift Micro's Kaniko builder (~512 MiB RAM) cannot compile Ruby C/C++ gems
# and Vite bundles from source, so .github/workflows/hyperlift-image.yml builds
# docker/hyperlift/Dockerfile.build on GitHub Actions and publishes it to GHCR.
ARG IMAGE_TAG=hyperlift
FROM ghcr.io/khanhlegood1/gumroad:${IMAGE_TAG}

WORKDIR /app
