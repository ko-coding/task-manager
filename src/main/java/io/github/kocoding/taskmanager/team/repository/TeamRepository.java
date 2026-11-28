package io.github.kocoding.taskmanager.team.repository;

import java.util.Optional;

import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Query;

import io.github.kocoding.taskmanager.team.entity.Team;
import jakarta.persistence.LockModeType;

public interface TeamRepository extends JpaRepository<Team, Long> {

    Optional<Team> findByCodeHash(String codeHash);

    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("select t from Team t where t.id = :teamId")
    Optional<Team> findByIdForUpdate(Long teamId);

}
