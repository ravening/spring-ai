package com.example.bankazure.storage;

/**
 * Binary artifact storage for user uploads ({@code uploads/<docId>__<filename>}) and
 * synthesized voice answers ({@code audio/<runId>.mp3}). The default implementation
 * keeps files on local disk; the Azure deployment uses Blob Storage
 * ({@code bank.storage.type=blob}).
 */
public interface ArtifactStore {

    void save(String key, byte[] content, String contentType);

    /** Returns the artifact content, or {@code null} when the key does not exist. */
    byte[] load(String key);

    void delete(String key);

    boolean exists(String key);
}
