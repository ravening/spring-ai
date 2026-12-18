package com.example.bankazure.proactive;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

@Component
public class MerchantClassificationProperties {

    private final boolean aiEnabled;
    private final double minimumConfidence;
    private final int maxBatchSize;

    public MerchantClassificationProperties(
            @Value("${bank.proactive.classification.ai-enabled:true}") boolean aiEnabled,
            @Value("${bank.proactive.classification.minimum-confidence:0.75}") double minimumConfidence,
            @Value("${bank.proactive.classification.max-batch-size:25}") int maxBatchSize) {
        this.aiEnabled = aiEnabled;
        this.minimumConfidence = Double.isFinite(minimumConfidence)
                ? Math.max(0.0, Math.min(1.0, minimumConfidence)) : 0.75;
        this.maxBatchSize = Math.max(1, Math.min(100, maxBatchSize));
    }

    public boolean aiEnabled() {
        return aiEnabled;
    }

    public double minimumConfidence() {
        return minimumConfidence;
    }

    public int maxBatchSize() {
        return maxBatchSize;
    }
}
