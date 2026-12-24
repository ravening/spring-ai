package com.example.bankazure.proactive;

import java.util.List;

public interface AiMerchantClassifier {

    record Request(String id, String merchant, String description) {
    }

    record Result(String id, String category, String group, double confidence) {
    }

    record BatchResult(List<Result> classifications) {
    }

    List<Result> classify(List<Request> requests);
}
