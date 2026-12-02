package com.example.bankazure.jobs;

import com.example.bankazure.jobs.JobDtos.JobResult;
import com.example.bankazure.jobs.JobDtos.JobRow;

/** Strategy for one job type. Validation runs at create/edit time and again at execution. */
public interface JobExecutor {

    String type();

    /** Throws ResponseStatusException on invalid payload. */
    void validate(String payload, String userId);

    JobResult execute(JobRow job);
}
