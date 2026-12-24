package com.example.bankazure.storage;

import java.io.IOException;
import java.io.UncheckedIOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;

/** Local-disk {@link ArtifactStore} used for development and tests. */
@Component
@ConditionalOnProperty(prefix = "bank.storage", name = "type", havingValue = "local", matchIfMissing = true)
public class LocalArtifactStore implements ArtifactStore {

    private final Path root;

    public LocalArtifactStore(StorageProperties properties) {
        this.root = Path.of(properties.localRoot()).toAbsolutePath();
    }

    @Override
    public void save(String key, byte[] content, String contentType) {
        Path target = resolve(key);
        try {
            Files.createDirectories(target.getParent());
            Files.write(target, content);
        }
        catch (IOException ex) {
            throw new UncheckedIOException("Could not store artifact " + key, ex);
        }
    }

    @Override
    public byte[] load(String key) {
        Path source = resolve(key);
        try {
            return Files.isRegularFile(source) ? Files.readAllBytes(source) : null;
        }
        catch (IOException ex) {
            throw new UncheckedIOException("Could not read artifact " + key, ex);
        }
    }

    @Override
    public void delete(String key) {
        try {
            Files.deleteIfExists(resolve(key));
        }
        catch (IOException ignored) {
        }
    }

    @Override
    public boolean exists(String key) {
        return Files.isRegularFile(resolve(key));
    }

    private Path resolve(String key) {
        Path resolved = root.resolve(key).normalize();
        if (!resolved.startsWith(root)) {
            throw new IllegalArgumentException("Artifact key escapes the storage root: " + key);
        }
        return resolved;
    }
}
