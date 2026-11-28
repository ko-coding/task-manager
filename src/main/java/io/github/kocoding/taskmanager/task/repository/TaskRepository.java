package io.github.kocoding.taskmanager.task.repository;

import java.time.LocalDate;

import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;

import io.github.kocoding.taskmanager.task.dto.TaskResponse;
import io.github.kocoding.taskmanager.task.entity.Task;
import io.github.kocoding.taskmanager.task.entity.TaskStatus;

public interface TaskRepository extends JpaRepository<Task, Long> {

    @Query(value = """
            select new io.github.kocoding.taskmanager.task.dto.TaskResponse(
                t.id, t.projectId, t.assignedTo, t.createdBy, t.title, t.description, t.status, t.dueDate, t.createdAt, t.updatedAt)
            from Task t
            where t.projectId = :projectId
                and (:status is null or t.status = :status)
                and (:assignedTo is null or t.assignedTo = :assignedTo)
                and lower(t.title) like lower(:pattern) escape '\\'
                and (cast(:dueDateFrom as LocalDate) is null or t.dueDate >= :dueDateFrom)
                and (cast(:dueDateTo as LocalDate) is null or t.dueDate <= :dueDateTo)
            """, countQuery = """
            select count(t)
            from Task t
            where t.projectId = :projectId
                and (:status is null or t.status = :status)
                and (:assignedTo is null or t.assignedTo = :assignedTo)
                and lower(t.title) like lower(:pattern) escape '\\'
                and (cast(:dueDateFrom as LocalDate) is null or t.dueDate >= :dueDateFrom)
                and (cast(:dueDateTo as LocalDate) is null or t.dueDate <= :dueDateTo)
            """)
    Page<TaskResponse> findTasks(Long projectId, TaskStatus status, Long assignedTo, String pattern,
            LocalDate dueDateFrom, LocalDate dueDateTo, Pageable pageable);

    @Modifying
    @Query("delete from Task t where t.projectId = :projectId")
    void deleteByProjectId(Long projectId);

    @Modifying
    @Query("delete from Task t where t.projectId in (select p.id from Project p where p.teamId = :teamId)")
    void deleteByTeamId(Long teamId);

    @Modifying
    @Query("update Task t set t.assignedTo = null, t.updatedAt = current_timestamp where t.projectId = :projectId and t.assignedTo = :userId")
    void clearAssignee(Long projectId, Long userId);

    @Modifying
    @Query("update Task t set t.assignedTo = null, t.updatedAt = current_timestamp where t.projectId in (select p.id from Project p where p.teamId = :teamId) and t.assignedTo = :userId")
    void clearAssigneeByTeamId(Long teamId, Long userId);

}
