#!/bin/bash

# Ensure the script stops if any command fails
set -e

# Define variables
IMAGE_NAME=superset_glific_prod  # Dynamic image name

# Build the Docker image
echo "Building Docker image: $IMAGE_NAME"
if docker build --tag $IMAGE_NAME .; then
    echo "Docker image built successfully: $IMAGE_NAME"
else
    echo "Error: Failed to build Docker image: $IMAGE_NAME"
    exit 1
fi
